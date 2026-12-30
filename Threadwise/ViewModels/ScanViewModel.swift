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

    // 存入衣櫃前可編輯的基本資料：分析後由 AI 推測值預填，使用者確認後才會寫入
    var name = ""
    var color = ""
    var season = Constants.seasons[0]
    var category = Constants.categories[0]

    // 照護指南
    var isGenerating = false
    var guide: CareGuideResult?
    var guideError: String?

    private let service: FabricAIService

    init(service: FabricAIService = AppContainer.aiService) {
        self.service = service
    }

    private var hasCareLabel: Bool { analysis?.hasCareLabel ?? false }

    /// 預覽用：優先顯示衣物照片，洗標單獨辨識時顯示洗標
    var previewImage: Data? { garmentImage ?? labelImage }

    /// 只拍了洗標：一次性判斷，不能存入衣櫃，除非補上衣物照片
    var isLabelOnlyResult: Bool { analysis?.isLabelOnly == true }

    /// 兩張照片都有時一律視為有洗標，避免洗標照片被無聲忽略
    var effectiveHasLabel: Bool { hasLabelPhoto || (garmentImage != nil && labelImage != nil) }

    /// 條件：
    /// - 開關關：只有衣物 → 可分析；只有洗標 → 可分析（一次性判斷，不儲存）；兩者都有 → 視為有洗標
    /// - 開關開：衣物與洗標照片都要有
    var canAnalyze: Bool {
        if hasLabelPhoto { return garmentImage != nil && labelImage != nil }
        return garmentImage != nil || labelImage != nil
    }

    /// 只有洗標、不會被儲存的一次性判斷
    var isLabelOnlyInput: Bool { !hasLabelPhoto && garmentImage == nil && labelImage != nil }

    var garmentSlotHint: String? {
        if hasLabelPhoto && garmentImage == nil {
            return String(localized: "已選「有洗標」，還需要衣物照片。")
        }
        return nil
    }

    var labelSlotHint: String? {
        if hasLabelPhoto && labelImage == nil {
            return String(localized: "已選「有洗標」，還需要洗標照片。")
        }
        if isLabelOnlyInput {
            return String(localized: "只有洗標：可以分析，但只是一次性判斷，不會被儲存。要存進衣櫃請再補衣物照片。")
        }
        return nil
    }

    var missingPhotoHint: String? {
        guard !isAnalyzing, !canAnalyze else { return nil }
        return String(localized: "請至少拍或選一張照片。")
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
        // 關閉開關且已有衣物照片時，洗標照片不會被儲存，直接移除；只有洗標時保留作一次性判斷
        if !value, garmentImage != nil { labelImage = nil }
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
                labelImage: labelImage
            )
            analysis = result
            selectedMaterial = MaterialType.classify(result.predictedMaterial)
            customMaterial = selectedMaterial == .other ? result.predictedMaterial : ""
            prefillBasicInfo(from: result)
            path = [.analysis]
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 以 AI 推測值預填基本資料；AI 無法判斷的欄位留空（顏色空白、季節「其他」都視為未填）。材質不在此處理，仍須人工確認
    private func prefillBasicInfo(from result: FabricAnalysisResult) {
        name = result.name ?? ""
        category = result.category
        color = result.color ?? ""
        season = Constants.seasons.contains(result.season ?? "") ? (result.season ?? Constants.seasons[0]) : Constants.seasons[0]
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

    /// 洗標單獨辨識後，使用者選擇「要一起存進衣櫃」：洗標照片留在洗標欄位並打開開關，回到輸入頁補衣物照片
    func continueWithGarment() {
        guard isLabelOnlyResult, let label = labelImage ?? garmentImage else { return }
        garmentImage = nil
        labelImage = label
        hasLabelPhoto = true
        errorMessage = nil
        showsLabelCarriedNotice = true
        clearResults()
        path = []
    }

    /// 使用者按下儲存後才寫入 SwiftData
    func save(uid: String, context: ModelContext) throws {
        guard let analysis, let guide, !isLabelOnlyResult, garmentImage != nil else { return }
        let trimmedColor = color.trimmingCharacters(in: .whitespacesAndNewlines)
        let garment = Garment(
            ownerUID: uid,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            category: category,
            imageData: garmentImage,
            material: finalMaterial,
            materialConfirmed: isMaterialConfirmed,
            color: trimmedColor.isEmpty ? nil : trimmedColor,
            season: season == Constants.seasons[0] ? nil : season,
            hasCareLabel: hasCareLabel || labelImage != nil,
            careLabelText: labelText,
            careLabelImageData: labelImage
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
        name = ""
        color = ""
        season = Constants.seasons[0]
        category = Constants.categories[0]
        analysis = nil
        choice = nil
        guide = nil
        guideError = nil
    }
}
