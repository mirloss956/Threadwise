import Foundation
import Observation
import SwiftData

/// 穿搭推薦：取得氣溫、請 AI 從衣櫃挑一套、換一套、存成 OOTD
@MainActor
@Observable
final class OutfitRecommendationViewModel {
    var date: Date
    var occasion = ""
    var tempMax = ""
    var tempMin = ""
    var location = ""
    var weatherCode: Int?

    var isFetchingWeather = false
    var weatherMessage: String?
    var isRecommending = false
    var errorMessage: String?
    /// 衣櫃衣物不足以搭出一套時的說明
    var insufficientMessage: String?

    private(set) var recommended: [Garment] = []
    private(set) var reason = ""

    private var autoMax = ""
    private var autoMin = ""
    private var autoLocation = ""
    private var locationIsDefault = false
    /// 這次已推薦過的組合，換一套時請 AI 避開
    private var shown: [[UUID]] = []

    private let service: FabricAIService

    init(date: Date = .now, service: FabricAIService = AppContainer.aiService) {
        self.date = Calendar.current.startOfDay(for: date)
        self.service = service
    }

    var hasRecommendation: Bool { !recommended.isEmpty }

    /// 欄位內容和最後一次自動結果不同，就是使用者手動改過
    private var manualEdited: Bool { tempMax != autoMax || tempMin != autoMin }

    // MARK: - 氣溫

    /// 使用者手動改過的氣溫與地點，不會被自動結果覆蓋
    func fetchWeather() async {
        let locationEdited = location != autoLocation
        guard !(manualEdited && locationEdited) else { return }
        isFetchingWeather = true
        weatherMessage = nil
        defer { isFetchingWeather = false }
        do {
            let weather = try await WeatherService.shared.weather(on: date)
            if !manualEdited {
                autoMax = String(Int(weather.tempMax.rounded()))
                autoMin = String(Int(weather.tempMin.rounded()))
                tempMax = autoMax
                tempMin = autoMin
                weatherCode = weather.code
            }
            if !locationEdited {
                autoLocation = weather.isDefaultLocation ? String(localized: "台北") : (weather.locationName ?? "")
                location = autoLocation
                locationIsDefault = weather.isDefaultLocation
            }
        } catch {
            weatherMessage = error.localizedDescription
        }
    }

    /// 氣溫換了天，之前的推薦就不適用
    func resetRecommendation() {
        recommended = []
        reason = ""
        shown = []
        errorMessage = nil
        insufficientMessage = nil
    }

    // MARK: - 推薦

    /// 衣櫃是否搭得出一套：一件洋裝，或一件上衣加一件褲子／裙子
    static func canBuildOutfit(from garments: [Garment]) -> Bool {
        let categories = Set(garments.map(\.category))
        return categories.contains("洋裝")
            || (categories.contains("上衣") && (categories.contains("褲子") || categories.contains("裙子")))
    }

    /// avoidingShown 為 true 時（換一套）會請 AI 避開已推薦過的組合
    func recommend(from wardrobe: [Garment], avoidingShown: Bool) async {
        errorMessage = nil
        insufficientMessage = nil
        let high = Double(tempMax.trimmingCharacters(in: .whitespaces))
        let low = Double(tempMin.trimmingCharacters(in: .whitespaces))
        guard let top = high ?? low, let bottom = low ?? high else {
            errorMessage = String(localized: "請先取得或輸入氣溫。")
            return
        }
        guard Self.canBuildOutfit(from: wardrobe) else {
            recommended = []
            reason = ""
            insufficientMessage = String(localized: "衣櫃裡的衣物還不夠搭出一套。至少需要一件上衣加一件褲子或裙子，或是一件洋裝。")
            return
        }

        isRecommending = true
        defer { isRecommending = false }
        let candidates = wardrobe
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(80)
            .map(Self.candidate)
        let weather = OutfitWeatherContext(
            tempMax: max(top, bottom),
            tempMin: min(top, bottom),
            weatherCode: weatherCode,
            locationName: location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : location
        )
        do {
            let result = try await service.recommendOutfit(
                weather: weather,
                occasion: occasion,
                wardrobe: candidates,
                avoiding: avoidingShown ? shown : []
            )
            // 再用衣櫃確認一次：只接受確實存在的衣物
            let byID = Dictionary(wardrobe.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let garments = result.garmentIDs.compactMap { byID[$0] }
            guard garments.count == result.garmentIDs.count, !garments.isEmpty else {
                throw AIError.invalidResponse
            }
            recommended = garments.sorted { rank($0.category) < rank($1.category) }
            reason = result.reason
            shown = Array((shown + [result.garmentIDs]).suffix(5))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func rank(_ category: String) -> Int {
        Constants.categories.firstIndex(of: category) ?? Constants.categories.count
    }

    private static func candidate(_ garment: Garment) -> RecommendationCandidate {
        // 資料中沒有「待洗」旗標，改用「自上次清洗後穿過幾次」提示 AI 避開穿太多次的衣物
        let washedAt = garment.latestWashRecord?.date ?? .distantPast
        let wears = garment.sortedOutfits.filter { $0.date > washedAt }.count
        return RecommendationCandidate(
            id: garment.id,
            name: garment.name,
            category: garment.category,
            color: garment.color ?? "未填",
            material: MaterialType.displayName(for: garment.material),
            season: garment.season ?? "未填",
            wearsSinceWash: wears
        )
    }

    // MARK: - 存成 OOTD

    /// 這天已有穿搭紀錄就回傳它（存檔時會保留照片，只換掉衣物連結）
    func existingEntry(uid: String, in context: ModelContext) -> OutfitEntry? {
        let day = Calendar.current.startOfDay(for: date)
        return try? context.fetch(
            FetchDescriptor<OutfitEntry>(predicate: #Predicate { $0.ownerUID == uid && $0.date == day })
        ).first
    }

    /// 把推薦的這套存成當天的 OOTD，每件衣物直接連結衣櫃衣物
    @discardableResult
    func saveAsOutfit(uid: String, in context: ModelContext) -> Bool {
        guard hasRecommendation else { return false }
        let entry: OutfitEntry
        if let existing = existingEntry(uid: uid, in: context) {
            entry = existing
        } else {
            entry = OutfitEntry(ownerUID: uid, date: date, photoData: nil)
            context.insert(entry)
        }
        entry.tempMax = Double(tempMax.trimmingCharacters(in: .whitespaces))
        entry.tempMin = Double(tempMin.trimmingCharacters(in: .whitespaces))
        entry.weatherCode = weatherCode
        entry.weatherIsManual = manualEdited
        let trimmedLocation = location.trimmingCharacters(in: .whitespacesAndNewlines)
        if locationIsDefault && location == autoLocation {
            entry.locationIsDefault = true
            entry.locationName = nil
        } else {
            entry.locationIsDefault = nil
            entry.locationName = trimmedLocation.isEmpty ? nil : trimmedLocation
        }
        let trimmedOccasion = occasion.trimmingCharacters(in: .whitespacesAndNewlines)
        if entry.note == nil, !trimmedOccasion.isEmpty { entry.note = trimmedOccasion }
        entry.outfitItems = recommended.map {
            OutfitItem(name: $0.name, category: $0.category, color: $0.color ?? "", candidateIDs: [], linkedGarmentID: $0.id)
        }
        entry.linkedGarments = recommended
        entry.status = .done
        do {
            try context.save()
            return true
        } catch {
            errorMessage = String(localized: "儲存失敗，請重試。")
            return false
        }
    }
}
