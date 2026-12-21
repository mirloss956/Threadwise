import Foundation
import Observation
import SwiftData

/// 新增穿搭：存檔、取氣溫、AI 辨識衣物並收錄進衣櫃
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

    /// 辨識照片中的衣物，新衣物存進衣櫃，已有的（同類型且同顏色）直接關聯。
    /// 失敗時保留穿搭紀錄，狀態設為 failed，之後可重新分析。
    func analyze(_ entry: OutfitEntry, in context: ModelContext) async {
        guard let photo = entry.photoData else { return }
        entry.status = .analyzing
        try? context.save()
        do {
            let detected = try await service.detectOutfitGarments(imageData: photo)
            let uid = entry.ownerUID
            let existing = (try? context.fetch(
                FetchDescriptor<Garment>(predicate: #Predicate { $0.ownerUID == uid })
            )) ?? []
            for item in detected {
                let garment = existing.first { Self.isSame($0, item) } ?? makeGarment(item, photo: photo, uid: uid, context: context)
                if !entry.garments.contains(where: { $0.id == garment.id }) {
                    entry.garments.append(garment)
                }
            }
            entry.status = .done
        } catch {
            entry.status = .failed
        }
        try? context.save()
    }

    private func makeGarment(_ item: DetectedGarment, photo: Data, uid: String, context: ModelContext) -> Garment {
        let material = MaterialType.classify(item.predictedMaterial)
        let garment = Garment(
            ownerUID: uid,
            name: item.name,
            category: item.category,
            // 裁切失敗就用整張全身照
            imageData: ImageService.crop(photo, box: item.box) ?? photo,
            material: material == .unknown ? nil : item.predictedMaterial,
            // 只憑全身照推測的材質一律視為未確認
            materialConfirmed: false,
            color: item.color.isEmpty ? nil : item.color,
            notes: "由穿搭照片自動收錄，材質為 AI 推測，請自行確認。"
        )
        context.insert(garment)
        return garment
    }

    private static func isSame(_ garment: Garment, _ item: DetectedGarment) -> Bool {
        garment.category == item.category
            && (garment.color ?? "").trimmingCharacters(in: .whitespaces)
                .caseInsensitiveCompare(item.color.trimmingCharacters(in: .whitespaces)) == .orderedSame
            && !item.color.isEmpty
    }
}
