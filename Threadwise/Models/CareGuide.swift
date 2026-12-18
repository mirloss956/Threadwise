import Foundation
import SwiftData

@Model
final class CareGuide {
    var id: UUID
    var washing: String
    var bleaching: String
    var drying: String
    var ironing: String
    var warnings: [String]
    var basis: String
    var overallCaution: String
    /// 產生指南時使用的材質，用來判斷指南是否過期
    var materialUsed: String
    var createdAt: Date
    var garment: Garment?

    init(result: CareGuideResult, materialUsed: String) {
        self.id = UUID()
        self.washing = result.washing
        self.bleaching = result.bleaching
        self.drying = result.drying
        self.ironing = result.ironing
        self.warnings = result.warnings
        self.basis = result.basis
        self.overallCaution = result.overallCaution
        self.materialUsed = materialUsed
        self.createdAt = .now
    }

    var asResult: CareGuideResult {
        CareGuideResult(
            washing: washing, bleaching: bleaching, drying: drying, ironing: ironing,
            warnings: warnings, basis: basis, overallCaution: overallCaution
        )
    }
}

/// Gemini 照護指南回應
struct CareGuideResult: Decodable, Hashable {
    var washing: String
    var bleaching: String
    var drying: String
    var ironing: String
    var warnings: [String]
    var basis: String
    var overallCaution: String
}
