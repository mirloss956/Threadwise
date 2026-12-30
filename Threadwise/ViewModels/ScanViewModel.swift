import Observation
import PhotosUI
import SwiftData
import SwiftUI

enum ScanStep: Hashable { case analysis, guide }

enum ConfirmChoice: String, CaseIterable, Identifiable {
    case accept = "正確"
    case modify = "修改"
    case unsure = "無法確認"

    var id: String { rawValue }
}

@MainActor
@Observable
final class ScanViewModel {
    var path: [ScanStep] = []

    // 輸入
    var imageData: Data?
    var category = Constants.categories[0]
    var hasCareLabel = false
    var careLabelText = ""
    var notes = ""

    // 分析與確認
    var isAnalyzing = false
    var errorMessage: String?
    var analysis: FabricAnalysisResult?
    var choice: ConfirmChoice?
    var selectedMaterial: MaterialType = .unknown
    var customMaterial = ""

    // 照護指南
    var isGenerating = false
    var guide: CareGuideResult?
    var guideError: String?

    private let service: FabricAIService

    init(service: FabricAIService = AppContainer.aiService) {
        self.service = service
    }

    var finalMaterial: String {
        guard choice == .modify else { return analysis?.predictedMaterial ?? MaterialType.unknown.rawValue }
        if selectedMaterial == .other {
            let custom = customMaterial.trimmingCharacters(in: .whitespaces)
            return custom.isEmpty ? MaterialType.other.rawValue : custom
        }
        return selectedMaterial.rawValue
    }

    var isMaterialConfirmed: Bool {
        (choice == .accept || choice == .modify)
            && MaterialType.classify(finalMaterial) != .unknown
    }

    private var labelText: String? {
        let text = careLabelText.trimmingCharacters(in: .whitespacesAndNewlines)
        return hasCareLabel && !text.isEmpty ? text : nil
    }

    private var noteText: String? {
        let text = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    func setImage(_ data: Data) {
        imageData = data
        errorMessage = nil
        clearResults()
    }

    /// 使用者確認洗標掃描結果後，帶入洗標內容；已有手動輸入的內容時接在後面，不覆蓋
    func applyCareLabel(_ result: CareLabelResult) {
        let scanned = result.asLabelText
        let existing = careLabelText.trimmingCharacters(in: .whitespacesAndNewlines)
        hasCareLabel = true
        careLabelText = existing.isEmpty ? scanned : existing + "\n" + scanned
        clearResults()
    }

    func analyze() async {
        guard !isAnalyzing else { return }
        guard let imageData else {
            errorMessage = String(localized: "請先選擇照片。")
            return
        }
        isAnalyzing = true
        errorMessage = nil
        clearResults()
        defer { isAnalyzing = false }
        let combined = [labelText.map { "洗標內容：\($0)" }, noteText]
            .compactMap { $0 }
            .joined(separator: "\n")
        do {
            let result = try await service.analyzeFabric(
                imageData: imageData,
                garmentCategory: category,
                hasCareLabel: hasCareLabel,
                notes: combined.isEmpty ? nil : combined
            )
            analysis = result
            selectedMaterial = MaterialType.classify(result.predictedMaterial)
            customMaterial = selectedMaterial == .other ? result.predictedMaterial : ""
            path = [.analysis]
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func generateGuide() async {
        guard !isGenerating, choice != nil else { return }
        isGenerating = true
        guideError = nil
        guide = nil
        defer { isGenerating = false }
        do {
            guide = try await service.generateCareGuide(
                material: finalMaterial,
                materialIsConfirmed: isMaterialConfirmed,
                garmentCategory: category,
                hasCareLabel: hasCareLabel,
                careLabelText: labelText,
                notes: noteText
            )
            path = [.analysis, .guide]
        } catch {
            guideError = error.localizedDescription
        }
    }

    /// 使用者按下儲存後才寫入 SwiftData
    func save(name: String, color: String, season: String, uid: String, context: ModelContext) throws {
        guard let analysis, let guide else { return }
        let garment = Garment(
            ownerUID: uid,
            name: name,
            category: category,
            imageData: imageData,
            material: finalMaterial,
            materialConfirmed: isMaterialConfirmed,
            color: color.isEmpty ? nil : color,
            season: season == Constants.seasons[0] ? nil : season,
            hasCareLabel: hasCareLabel,
            careLabelText: labelText,
            notes: noteText
        )
        context.insert(garment)

        let analysisModel = FabricAnalysis(result: analysis, userConfirmed: isMaterialConfirmed)
        context.insert(analysisModel)
        analysisModel.garment = garment

        let guideModel = CareGuide(result: guide, materialUsed: finalMaterial)
        context.insert(guideModel)
        guideModel.garment = garment

        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func reset() {
        path = []
        imageData = nil
        category = Constants.categories[0]
        hasCareLabel = false
        careLabelText = ""
        notes = ""
        errorMessage = nil
        clearResults()
    }

    private func clearResults() {
        analysis = nil
        choice = nil
        guide = nil
        guideError = nil
    }
}
