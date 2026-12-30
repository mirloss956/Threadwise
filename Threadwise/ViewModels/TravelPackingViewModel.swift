import Foundation
import Observation
import SwiftData

/// 旅行打包清單：搜尋目的地、取得旅行期間天氣、請 AI 從衣櫃挑選並存成清單
@MainActor
@Observable
final class TravelPackingViewModel {
    static let maxTripDays = 30

    var query = ""
    private(set) var results: [GeocodedPlace] = []
    private(set) var selectedPlace: GeocodedPlace?
    private(set) var isSearching = false
    private(set) var hasSearched = false
    var searchMessage: String?

    var startDate = Calendar.current.startOfDay(for: .now)
    /// true：輸入天數；false：選回程日期
    var usesDayCount = false
    var endDate = Calendar.current.date(byAdding: .day, value: 2, to: Calendar.current.startOfDay(for: .now)) ?? .now
    var dayCount = 3
    var purpose = ""

    var isGenerating = false
    var errorMessage: String?

    private let service: FabricAIService

    init(service: FabricAIService = AppContainer.aiService) {
        self.service = service
    }

    // MARK: - 日期

    var earliestStart: Date { Calendar.current.startOfDay(for: .now) }
    var latestStart: Date { Calendar.current.date(byAdding: .year, value: 1, to: earliestStart) ?? earliestStart }

    var resolvedEnd: Date {
        let calendar = Calendar.current
        if usesDayCount {
            return calendar.date(byAdding: .day, value: max(dayCount, 1) - 1, to: startDate) ?? startDate
        }
        return calendar.startOfDay(for: endDate)
    }

    var tripDays: Int {
        (Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: startDate), to: resolvedEnd).day ?? 0) + 1
    }

    var dateError: String? {
        if tripDays < 1 { return String(localized: "回程日期不能早於出發日期。") }
        if tripDays > Self.maxTripDays { return String(localized: "旅行天數最多 \(Self.maxTripDays) 天。") }
        return nil
    }

    /// 出發日往後移時，回程日期不能比出發日早
    func startDateChanged() {
        if endDate < startDate { endDate = startDate }
    }

    // MARK: - 目的地

    func search() async {
        searchMessage = nil
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearching = true
        defer { isSearching = false }
        do {
            results = try await TravelService.searchPlaces(trimmed)
            hasSearched = true
            if results.isEmpty { searchMessage = String(localized: "找不到這個地點，換個名稱再試試。") }
        } catch {
            results = []
            searchMessage = error.localizedDescription
        }
    }

    func select(_ place: GeocodedPlace) {
        selectedPlace = place
        query = place.displayName
        results = []
        searchMessage = nil
        hasSearched = false
    }

    /// 使用者改了搜尋文字，先前選的地點就不再適用
    func queryChanged() {
        if let selectedPlace, selectedPlace.displayName != query { self.selectedPlace = nil }
    }

    var canGenerate: Bool { selectedPlace != nil && dateError == nil && !isGenerating }

    // MARK: - 產生清單

    /// 成功時已寫入 SwiftData 並回傳新清單
    func generate(uid: String, wardrobe: [Garment], in context: ModelContext) async -> TravelPackingList? {
        errorMessage = nil
        guard let place = selectedPlace else {
            errorMessage = String(localized: "請先搜尋並選擇目的地。")
            return nil
        }
        if let dateError {
            errorMessage = dateError
            return nil
        }
        guard !wardrobe.isEmpty else {
            errorMessage = String(localized: "衣櫃還沒有衣物，請先新增衣物再產生打包清單。")
            return nil
        }
        isGenerating = true
        defer { isGenerating = false }

        let start = Calendar.current.startOfDay(for: startDate)
        let end = resolvedEnd
        do {
            let weather = try await TravelService.weather(
                latitude: place.latitude, longitude: place.longitude, from: start, to: end
            )
            let targets = PackingPlanner.targets(dayCount: tripDays, days: weather.days)
            let trimmedPurpose = purpose.trimmingCharacters(in: .whitespacesAndNewlines)
            let trip = PackingTripContext(
                destination: place.displayName,
                purpose: trimmedPurpose.isEmpty ? nil : trimmedPurpose,
                dayCount: tripDays,
                days: weather.days,
                targets: targets
            )
            let candidates = wardrobe
                .sorted { $0.createdAt > $1.createdAt }
                .prefix(100)
                .map(OutfitRecommendationViewModel.candidate)
            let result = try await service.recommendPacking(trip: trip, wardrobe: candidates)

            // 再用衣櫃確認一次：只接受確實存在的衣物
            let byID = Dictionary(wardrobe.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let chosen = result.garmentIDs.compactMap { byID[$0] }
            guard !chosen.isEmpty else { throw AIError.invalidResponse }
            let selected = PackingPlanner.trim(chosen, targets: targets)
                .sorted { rank($0.category) < rank($1.category) }

            let items = selected.map { garment -> PackingItem in
                let care = PackingPlanner.careInfo(for: garment)
                return PackingItem(
                    garmentID: garment.id, name: garment.name, category: garment.category,
                    careNote: care.note, washableOnTrip: care.washable
                )
            }
            var supplements = PackingPlanner.supplements(selected: selected, wardrobe: wardrobe, targets: targets)
            for text in result.missing where !supplements.contains(text) { supplements.append(text) }

            let list = TravelPackingList(
                ownerUID: uid,
                destination: place.displayName,
                latitude: place.latitude,
                longitude: place.longitude,
                startDate: start,
                endDate: end,
                purpose: trip.purpose,
                days: weather.days,
                items: items,
                supplements: supplements,
                summary: result.summary,
                weatherNote: weather.note,
                careTips: PackingPlanner.careTips(items: items, dayCount: tripDays)
            )
            context.insert(list)
            try context.save()
            return list
        } catch let error as LocalizedError {
            errorMessage = error.errorDescription ?? String(localized: "目前無法產生完整建議，請重試。")
            return nil
        } catch {
            errorMessage = String(localized: "儲存失敗，請重試。")
            return nil
        }
    }

    private func rank(_ category: String) -> Int {
        Constants.categories.firstIndex(of: category) ?? Constants.categories.count
    }
}
