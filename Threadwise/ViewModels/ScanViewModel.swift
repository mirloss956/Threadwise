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
    /// 使用者表示這件衣物有洗標；開啟後必須衣物與洗標照片都有才能分析
    var hasLabelPhoto = false
    /// 洗標單獨辨識完、使用者選擇要補拍衣服後，回到輸入頁時顯示的提示
    var showsLabelCarriedNotice = false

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

    /// 預覽用：優先顯示衣物照片，洗標單獨辨識時顯示洗標
    var previewImage: Data? { garmentImage ?? labelImage }

    /// 只拍了洗標：一次性判斷，不能存入衣櫃，除非補上衣物照片
    var isLabelOnlyResult: Bool { analysis?.isLabelOnly == true }

    /// 沒選「有洗標」只要衣物照片；選了就衣物與洗標照片都要有
    var canAnalyze: Bool {
        guard garmentImage != nil else { return false }
        return !hasLabelPhoto || labelImage != nil
    }

    var missingPhotoHint: String? {
        guard !isAnalyzing else { return nil }
        if garmentImage == nil && hasLabelPhoto && labelImage == nil {
            return String(localized: "請先拍或選衣物照片與洗標照片，才能開始分析。")
        }
        if garmentImage == nil { return String(localized: "請先拍或選衣物照片。") }
        if hasLabelPhoto && labelImage == nil { return String(localized: "已選「有洗標」，請再拍或選洗標照片。") }
        return nil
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
        guard let text = analysis?.careLabelText.trimmingCharacters(in: .whitespacesAndNewlines),
              hasCareLabel, !text.isEmpty else { return nil }
        return text
    }

    func setHasLabelPhoto(_ value: Bool) {
        hasLabelPhoto = value
        if !value { labelImage = nil }
        errorMessage = nil
        clearResults()
    }

    func setGarmentImage(_ data: Data) {
        garmentImage = data
        showsLabelCarriedNotice = false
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
        showsLabelCarriedNotice = false
        labelImage = nil
        clearResults()
    }

    func analyze() async {
        guard !isAnalyzing else { return }
        guard canAnalyze else {
            errorMessage = missingPhotoHint ?? String(localized: "請先選擇照片。")
            return
        }
        isAnalyzing = true
        errorMessage = nil
        clearResults()
        defer { isAnalyzing = false }
        do {
            let result = try await service.analyzeFabric(
                garmentImage: garmentImage,
                labelImage: hasLabelPhoto ? labelImage : nil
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

    /// 洗標單獨辨識後，使用者選擇「要一起存進衣櫃」：洗標照片移到洗標欄位，回到輸入頁補衣物照片
    func continueWithGarment() {
        guard isLabelOnlyResult, let label = garmentImage ?? labelImage else { return }
        garmentImage = nil
        labelImage = label
        hasLabelPhoto = true
        errorMessage = nil
        showsLabelCarriedNotice = true
        clearResults()
        path = []
    }

    /// 使用者按下儲存後才寫入 SwiftData
    func save(name: String, color: String, season: String, uid: String, context: ModelContext) throws {
        guard let analysis, let guide, !isLabelOnlyResult, garmentImage != nil else { return }
        let garment = Garment(
            ownerUID: uid,
            name: name,
            category: category,
            imageData: garmentImage,
            material: finalMaterial,
            materialConfirmed: isMaterialConfirmed,
            color: color.isEmpty ? nil : color,
            season: season == Constants.seasons[0] ? nil : season,
            hasCareLabel: hasCareLabel || hasLabelPhoto,
            careLabelText: labelText,
            careLabelImageData: hasLabelPhoto ? labelImage : nil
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
        hasLabelPhoto = false
        showsLabelCarriedNotice = false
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
