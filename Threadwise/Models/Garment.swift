import Foundation
import SwiftData

@Model
final class Garment {
    var id: UUID
    var ownerUID: String
    var name: String
    var category: String
    @Attribute(.externalStorage) var imageData: Data?
    var material: String?
    var materialConfirmed: Bool
    var color: String?
    var season: String?
    var hasCareLabel: Bool
    var careLabelText: String?
    /// 綁定在這件衣物上的洗標照片（可選，舊資料為 nil）；洗標不會單獨成為衣物
    @Attribute(.externalStorage) var careLabelImageData: Data?
    var notes: String?
    var createdAt: Date
    var updatedAt: Date
    /// 去背顯示設定（可選值，舊資料為 nil = 自動去背）："original" 表示改用原圖
    var cutoutMode: String?
    /// 去背嚴格程度 0~2（nil = 0）。原圖永遠保留在 imageData，去背只是衍生的顯示圖
    var cutoutStrength: Int?

    // 刪除衣物時一併刪除分析、指南與紀錄
    @Relationship(deleteRule: .cascade, inverse: \FabricAnalysis.garment)
    var analyses: [FabricAnalysis] = []
    @Relationship(deleteRule: .cascade, inverse: \CareGuide.garment)
    var guides: [CareGuide] = []
    @Relationship(deleteRule: .cascade, inverse: \CareRecord.garment)
    var records: [CareRecord] = []
    /// 穿過這件衣物的 OOTD（使用者確認後才會連結）
    @Relationship(inverse: \OutfitEntry.linkedGarments)
    var outfits: [OutfitEntry]? = []

    init(
        ownerUID: String,
        name: String,
        category: String,
        imageData: Data? = nil,
        material: String? = nil,
        materialConfirmed: Bool = false,
        color: String? = nil,
        season: String? = nil,
        hasCareLabel: Bool = false,
        careLabelText: String? = nil,
        careLabelImageData: Data? = nil,
        notes: String? = nil
    ) {
        self.id = UUID()
        self.ownerUID = ownerUID
        self.name = name
        self.category = category
        self.imageData = imageData
        self.material = material
        self.materialConfirmed = materialConfirmed
        self.color = color
        self.season = season
        self.hasCareLabel = hasCareLabel
        self.careLabelText = careLabelText
        self.careLabelImageData = careLabelImageData
        self.notes = notes
        self.createdAt = .now
        self.updatedAt = .now
    }

    var usesOriginalPhoto: Bool { cutoutMode == "original" }
    var resolvedCutoutStrength: Int { max(0, min(2, cutoutStrength ?? 0)) }

    var latestAnalysis: FabricAnalysis? { analyses.max { $0.analyzedAt < $1.analyzedAt } }
    var latestGuide: CareGuide? { guides.max { $0.createdAt < $1.createdAt } }
    var sortedRecords: [CareRecord] { records.sorted { $0.date > $1.date } }
    var sortedOutfits: [OutfitEntry] { (outfits ?? []).sorted { $0.date > $1.date } }
    var latestWashRecord: CareRecord? { sortedRecords.first { $0.includesWashing } }
}

/// Gemini 由單件衣物照片推測出的基本資料，用於新增衣物時快速自動帶入表單
struct GarmentSuggestion: Decodable, Hashable {
    var name: String
    var category: String
    var color: String
    var season: String
    var predictedMaterial: String
}

/// 批次匯入時，Gemini 由單張衣物照片推測出的資料；材質僅為推測，不代表已確認
struct BatchGarmentResult: Decodable, Hashable {
    var name: String
    var category: String
    var color: String
    var season: String
    var predictedMaterial: String
    var hasCareLabel: Bool
    var careLabelText: String
    /// 這張照片只有洗標、沒有衣物本體；洗標不能單獨成為衣物，批次匯入會預設不匯入
    var isLabelOnly: Bool?
}
