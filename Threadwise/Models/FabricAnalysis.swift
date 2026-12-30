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
    /// AI 由照片判斷的衣物類型（Constants.categories 其中之一）
    var category: String
    /// AI 判斷照片中是否有可讀的洗標
    var hasCareLabel: Bool
    /// AI 從洗標照片抄錄的內容，沒有洗標為空字串
    var careLabelText: String
    /// 只給了一張照片且內容是洗標、看不到衣物本體（一次性判斷，不存入衣櫃）
    var isLabelOnly: Bool?
    /// AI 由照片推測的名稱、顏色、季節（可選值；與批次匯入共用判斷邏輯），只作為存入衣櫃時的預填，使用者可修改
    var name: String?
    var color: String?
    var season: String?
}
