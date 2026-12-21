import Observation
import SwiftData

@MainActor
@Observable
final class GarmentDetailViewModel {
    var isGenerating = false
    var errorMessage: String?

    /// 手動新增或修改過材質的衣物，可在詳細頁產生指南
    func generateGuide(for garment: Garment, context: ModelContext) async {
        guard !isGenerating else { return }
        isGenerating = true
        errorMessage = nil
        defer { isGenerating = false }
        let material = garment.material ?? MaterialType.unknown.rawValue
        do {
            let result = try await AppContainer.aiService.generateCareGuide(
                material: material,
                materialIsConfirmed: garment.materialConfirmed,
                garmentCategory: garment.category,
                hasCareLabel: garment.hasCareLabel,
                careLabelText: garment.careLabelText,
                notes: garment.notes
            )
            let guide = CareGuide(result: result, materialUsed: material)
            context.insert(guide)
            guide.garment = garment
            try context.save()
        } catch let error as AIError {
            errorMessage = error.errorDescription
        } catch {
            context.rollback()
            errorMessage = String(localized: "儲存失敗，請重試。")
        }
    }
}
