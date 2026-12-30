import Foundation
import CryptoKit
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
    /// 自動調整後的顯示版照片（9:16，裝置端以 Vision 偵測人物後產生）。原始照片保留在 photoData。可選值，舊資料為 nil
    @Attribute(.externalStorage) var adjustedPhotoData: Data?
    /// 自動調整結果：cropped / padded / incomplete / unchanged / none。nil 表示尚未處理（含舊資料）
    var photoFitStatus: String?
    /// 產生調整版時所用原始照片的指紋；與目前照片不同就會重新處理
    var photoFitSourceFingerprint: String?
    /// 人物框 [x, y, w, h]，正規化座標（原點左上）。分別對應原圖與調整版，供顯示時依顯示框決定裁切範圍。可選值
    var photoPersonRect: [Double]?
    var adjustedPersonRect: [Double]?
    /// 使用者手動取消自動調整，固定顯示原圖。可選值，舊資料為 nil（視為未取消）
    var autoFitDisabled: Bool?
    /// 氣溫（攝氏）。取不到時為 nil，使用者可手動輸入
    var tempMax: Double?
    var tempMin: Double?
    var weatherCode: Int?
    /// 氣溫是自動取得還是手動輸入
    var weatherIsManual: Bool
    /// 取得氣溫的地點（縣市＋區名）。皆為可選值，舊資料升級後為 nil
    var locationName: String?
    /// 定位失敗而改用預設地點（台北）；此時 locationName 為 nil
    var locationIsDefault: Bool?
    /// notStarted / analyzing / done / failed
    var analysisStatus: String
    var createdAt: Date
    /// 最近一次比對所用照片的指紋（SHA256）。照片更換後與目前照片不同，就會自動重新比對。可選值，舊資料為 nil
    var analyzedPhotoFingerprint: String?
    /// 最近一次比對時的衣櫃指紋。衣櫃之後有新增、刪除或修改衣物，就與目前指紋不同，可提示使用者重新比對。可選值，舊資料為 nil
    var analyzedWardrobeFingerprint: String?
    /// 最近一次比對失敗的原因（已轉成使用者看得懂的文字）。可選值
    var analysisError: String?
    var analyzedAt: Date?

    /// 照片中辨識出的衣物與衣櫃比對結果。nil 表示尚未比對（含舊資料）
    var outfitItems: [OutfitItem]?
    /// 使用者已確認連結的衣櫃衣物（雙向，對應 Garment.outfits）
    @Relationship var linkedGarments: [Garment]? = []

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

    /// 目前照片的指紋
    var currentPhotoFingerprint: String? {
        guard let photoData else { return nil }
        return SHA256.hash(data: photoData).map { String(format: "%02x", $0) }.joined()
    }

    /// 顯示用照片：有調整版且使用者沒取消時用調整版，否則用原圖。
    /// 比對衣櫃與指紋一律用原圖（photoData），不受調整影響。
    var displayPhotoData: Data? {
        autoFitDisabled == true ? photoData : (adjustedPhotoData ?? photoData)
    }

    /// 目前顯示用照片對應的人物框
    var displayPersonRect: CGRect? {
        let values = (autoFitDisabled == true || adjustedPhotoData == nil) ? photoPersonRect : adjustedPersonRect
        guard let v = values, v.count == 4 else { return nil }
        return CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
    }

    /// 人物被切頭或切腳，無法補回，建議重拍
    var isPersonIncomplete: Bool { photoFitStatus == "incomplete" }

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
        if locationIsDefault == true { return String(localized: "台北市（預設）") }
        guard let name = locationName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    /// 月曆格子用的短版：只顯示最高溫
    var shortTemperatureText: String? {
        guard let value = tempMax ?? tempMin else { return nil }
        return "\(Int(value.rounded()))°"
    }
}

/// Gemini 從全身照辨識出的單件衣物，以及它在衣櫃中可能對應的衣物編號
struct DetectedGarment: Decodable, Hashable {
    var name: String
    var category: String
    var color: String
    var predictedMaterial: String
    /// 對應到送出的衣櫃清單中的編號（可能為空）
    var matchIndexes: [Int]?
}

/// 穿搭照片中的一件衣物。候選與連結都只存衣物 id，連結需使用者確認。
struct OutfitItem: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var category: String
    var color: String
    /// AI 找到的衣櫃候選（衣物 id），等待使用者確認
    var candidateIDs: [UUID]
    /// 使用者確認後的衣物 id
    var linkedGarmentID: UUID?
}
