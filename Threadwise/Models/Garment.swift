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
    var notes: String?
    var createdAt: Date
    var updatedAt: Date

    // 刪除衣物時一併刪除分析、指南與紀錄
    @Relationship(deleteRule: .cascade, inverse: \FabricAnalysis.garment)
    var analyses: [FabricAnalysis] = []
    @Relationship(deleteRule: .cascade, inverse: \CareGuide.garment)
    var guides: [CareGuide] = []
    @Relationship(deleteRule: .cascade, inverse: \CareRecord.garment)
    var records: [CareRecord] = []
    // 衣物被刪除時，只移除與穿搭紀錄的關聯，不刪除穿搭照片
    @Relationship(deleteRule: .nullify, inverse: \OutfitEntry.garments)
    var outfits: [OutfitEntry] = []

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
        self.notes = notes
        self.createdAt = .now
        self.updatedAt = .now
    }

    var latestAnalysis: FabricAnalysis? { analyses.max { $0.analyzedAt < $1.analyzedAt } }
    var latestGuide: CareGuide? { guides.max { $0.createdAt < $1.createdAt } }
    var sortedRecords: [CareRecord] { records.sorted { $0.date > $1.date } }
    var latestWashRecord: CareRecord? { sortedRecords.first { $0.includesWashing } }
}
