import Foundation
import Observation
import SwiftData

/// 新增穿搭：存檔、取氣溫、AI 辨識並截出照片中的衣物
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

    /// 辨識照片中的衣物並截出單品圖片，只用於顯示，不會收進衣櫃。
    /// 失敗時保留穿搭紀錄，狀態設為 failed，之後可重新分析。
    func analyze(_ entry: OutfitEntry, in context: ModelContext) async {
        guard let photo = entry.photoData else { return }
        entry.status = .analyzing
        try? context.save()
        do {
            let detected = try await service.detectOutfitGarments(imageData: photo)
            entry.detectedGarments = detected.map { item in
                DetectedOutfitGarment(
                    name: item.name,
                    category: item.category,
                    color: item.color,
                    // 裁切失敗就用整張全身照
                    imageData: ImageService.crop(photo, box: item.box) ?? photo
                )
            }
            entry.status = .done
        } catch {
            entry.status = .failed
        }
        try? context.save()
    }
}
