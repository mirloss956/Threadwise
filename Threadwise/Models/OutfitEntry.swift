import Foundation
import SwiftData

/// 某一天的穿搭紀錄（OOTD）。一天一筆。
@Model
final class OutfitEntry {
    var id: UUID
    var ownerUID: String
    /// 當天 00:00（使用者時區），用來對應月曆格子
    var date: Date
    @Attribute(.externalStorage) var photoData: Data?
    var note: String?
    /// 氣溫（攝氏）。取不到時為 nil，使用者可手動輸入
    var tempMax: Double?
    var tempMin: Double?
    var weatherCode: Int?
    /// 氣溫是自動取得還是手動輸入
    var weatherIsManual: Bool
    /// 取得氣溫的地點（城市／區名）。皆為可選值，舊資料升級後為 nil
    var locationName: String?
    /// 定位失敗而改用預設地點（台北）；此時 locationName 為 nil
    var locationIsDefault: Bool?
    /// notStarted / analyzing / done / failed
    var analysisStatus: String
    var createdAt: Date

    /// 照片中辨識並截出的衣物，只用於顯示，不會收進衣櫃
    var detectedGarments: [DetectedOutfitGarment] = []

    init(ownerUID: String, date: Date, photoData: Data?, note: String? = nil) {
        self.id = UUID()
        self.ownerUID = ownerUID
        self.date = Calendar.current.startOfDay(for: date)
        self.photoData = photoData
        self.note = note
        self.weatherIsManual = false
        self.analysisStatus = AnalysisStatus.notStarted.rawValue
        self.createdAt = .now
    }

    enum AnalysisStatus: String { case notStarted, analyzing, done, failed }

    var status: AnalysisStatus {
        get { AnalysisStatus(rawValue: analysisStatus) ?? .notStarted }
        set { analysisStatus = newValue.rawValue }
    }

    var temperatureText: String? {
        switch (tempMin, tempMax) {
        case let (low?, high?): "\(Int(low.rounded()))°–\(Int(high.rounded()))°"
        case let (nil, high?): "\(Int(high.rounded()))°"
        case let (low?, nil): "\(Int(low.rounded()))°"
        default: nil
        }
    }

    /// 顯示用地點：預設地點會標示「（預設）」；沒有紀錄時為 nil
    var locationText: String? {
        if locationIsDefault == true { return String(localized: "台北（預設）") }
        guard let name = locationName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    /// 月曆格子用的短版：只顯示最高溫
    var shortTemperatureText: String? {
        guard let value = tempMax ?? tempMin else { return nil }
        return "\(Int(value.rounded()))°"
    }
}

/// Gemini 從全身照辨識出的單件衣物
struct DetectedGarment: Decodable, Hashable {
    var name: String
    var category: String
    var color: String
    var predictedMaterial: String
    /// [ymin, xmin, ymax, xmax]，0–1000 相對座標
    var box: [Int]?
}

/// 從穿搭照片截出的單件衣物圖片，只用於顯示，不會存進衣櫃
struct DetectedOutfitGarment: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var category: String
    var color: String
    var imageData: Data
}
