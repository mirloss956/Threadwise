import Foundation
import SwiftData

@Model
final class FabricAnalysis {
    var id: UUID
    var predictedMaterial: String
    var confidence: String
    var visualEvidence: String
    var alternatives: [String]
    var limitations: [String]
    var needsMoreInfo: Bool
    var analyzedAt: Date
    var userConfirmed: Bool
    var garment: Garment?

    init(result: FabricAnalysisResult, userConfirmed: Bool) {
        self.id = UUID()
        self.predictedMaterial = result.predictedMaterial
        self.confidence = result.confidence
        self.visualEvidence = result.visualEvidence
        self.alternatives = result.alternatives
        self.limitations = result.limitations
        self.needsMoreInfo = result.needsMoreInfo
        self.analyzedAt = .now
        self.userConfirmed = userConfirmed
    }
}

/// Gemini 材質辨識回應
struct FabricAnalysisResult: Decodable, Hashable {
    var predictedMaterial: String
    var confidence: String
    var visualEvidence: String
    var alternatives: [String]
    var limitations: [String]
    var needsMoreInfo: Bool
    var conflictsWithLabel: Bool?
}
