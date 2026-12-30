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
    var garmentImage: Data?
    var labelImage: Data?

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

    var category: String { analysis?.category ?? Constants.categories[0] }
    private var hasCareLabel: Bool { analysis?.hasCareLabel ?? false }

    /// 預覽用：優先顯示衣物照片，只有洗標照片時顯示洗標
    var previewImage: Data? { garmentImage ?? labelImage }

    var canAnalyze: Bool { garmentImage != nil || labelImage != nil }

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
        guard let text = analysis?.careLabelText.trimmingCharacters(in: .whitespacesAndNewlines),
              hasCareLabel, !text.isEmpty else { return nil }
        return text
    }

    func setGarmentImage(_ data: Data) {
        garmentImage = data
        errorMessage = nil
        clearResults()
    }

    func setLabelImage(_ data: Data) {
        labelImage = data
        errorMessage = nil
        clearResults()
    }

    func removeGarmentImage() {
        garmentImage = nil
        clearResults()
    }

    func removeLabelImage() {
        labelImage = nil
        clearResults()
    }

    func analyze() async {
        guard !isAnalyzing else { return }
        guard canAnalyze else {
            errorMessage = String(localized: "請先選擇照片。")
            return
        }
        isAnalyzing = true
        errorMessage = nil
        clearResults()
        defer { isAnalyzing = false }
        do {
            let result = try await service.analyzeFabric(
                garmentImage: garmentImage,
                labelImage: labelImage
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
                notes: nil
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
            imageData: previewImage,
            material: finalMaterial,
            materialConfirmed: isMaterialConfirmed,
            color: color.isEmpty ? nil : color,
            season: season == Constants.seasons[0] ? nil : season,
            hasCareLabel: hasCareLabel,
            careLabelText: labelText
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
        garmentImage = nil
        labelImage = nil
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
