import Foundation
import Observation
import SwiftData

/// 新增穿搭：存檔、取氣溫、AI 辨識照片中的衣物並比對衣櫃
@MainActor
@Observable
final class OutfitViewModel {
    var isFetchingWeather = false
    var weatherMessage: String?

    private let service: FabricAIService

    init(service: FabricAIService = AppContainer.aiService) {
        self.service = service
    }

    func fetchWeather(for date: Date) async -> DayWeather? {
        isFetchingWeather = true
        weatherMessage = nil
        defer { isFetchingWeather = false }
        do {
            return try await WeatherService.shared.weather(on: date)
        } catch {
            weatherMessage = error.localizedDescription
            return nil
        }
    }

    /// 辨識照片中的衣物，並在使用者的衣櫃中找出可能對應的衣物。
    /// 只產生候選，不會自動連結；要使用者確認後才建立連結。
    /// 失敗時保留穿搭紀錄，狀態設為 failed，之後可重新比對。
    func analyze(_ entry: OutfitEntry, in context: ModelContext) async {
        guard let photo = entry.photoData else { return }
        entry.status = .analyzing
        try? context.save()
        let uid = entry.ownerUID
        let wardrobe = Array(((try? context.fetch(FetchDescriptor<Garment>(
            predicate: #Predicate { $0.ownerUID == uid },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        ))) ?? []).prefix(60))
        do {
            let detected = try await service.matchOutfitGarments(
                imageData: photo,
                wardrobe: wardrobe.map {
                    WardrobeEntry(
                        name: $0.name,
                        category: $0.category,
                        color: $0.color ?? "未填",
                        material: MaterialType.displayName(for: $0.material)
                    )
                }
            )
            // 重新比對時，已確認的連結保留；其餘重新產生候選
            let kept = (entry.outfitItems ?? []).filter { $0.linkedGarmentID != nil }
            let keptIDs = Set(kept.compactMap(\.linkedGarmentID))
            let fresh = detected.map { item in
                OutfitItem(
                    name: item.name,
                    category: item.category,
                    color: item.color,
                    candidateIDs: (item.matchIndexes ?? []).map { wardrobe[$0].id }.filter { !keptIDs.contains($0) }
                )
            }
            entry.outfitItems = kept + fresh
            entry.status = .done
        } catch {
            entry.status = .failed
        }
        try? context.save()
    }

    /// 使用者確認：把這件衣物與穿搭雙向連結
    func confirm(_ garment: Garment, for item: OutfitItem, in entry: OutfitEntry, context: ModelContext) {
        guard var items = entry.outfitItems, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].linkedGarmentID = garment.id
        items[index].candidateIDs = []
        entry.outfitItems = items
        if !(entry.linkedGarments ?? []).contains(where: { $0.id == garment.id }) {
            entry.linkedGarments = (entry.linkedGarments ?? []) + [garment]
        }
        try? context.save()
    }

    /// 這些候選都不對：清掉候選，顯示為沒有對應
    func rejectCandidates(for item: OutfitItem, in entry: OutfitEntry, context: ModelContext) {
        guard var items = entry.outfitItems, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].candidateIDs = []
        entry.outfitItems = items
        try? context.save()
    }

    /// 取消連結
    func unlink(_ item: OutfitItem, in entry: OutfitEntry, context: ModelContext) {
        guard var items = entry.outfitItems, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        if let id = item.linkedGarmentID {
            entry.linkedGarments = (entry.linkedGarments ?? []).filter { $0.id != id }
        }
        items[index].linkedGarmentID = nil
        entry.outfitItems = items
        try? context.save()
    }
}
