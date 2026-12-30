import SwiftUI

struct AnalysisView: View {
    @Bindable var model: ScanViewModel

    var body: some View {
        ScrollView {
            if let result = model.analysis {
                VStack(alignment: .leading, spacing: 20) {
                    GarmentImage(data: model.previewImage).frame(height: 240)
                    EditorialHeader(
                        title: MaterialType.displayName(for: result.predictedMaterial),
                        kicker: "可能材質（AI 推測）"
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        Text("信心程度：\(confidenceText(result.confidence))").font(AppFonts.headline)
                        Text("這是模型自己的估計，不等同科學機率。")
                            .font(AppFonts.caption)
                            .foregroundStyle(AppColors.taupeText)
                    }
                    Text("AI 判斷：\(model.category.localized)・\(result.hasCareLabel ? String(localized: "有洗標") : String(localized: "未看到洗標"))")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                    if result.confidence == "low" || result.needsMoreInfo {
                        ErrorText(message: "資訊不足，建議以保守方式照護，或補拍洗標後重新分析。")
                    }
                    if result.conflictsWithLabel == true {
                        ErrorText(message: "照片推測與洗標上的成分不一致，請以原始洗標為準。")
                    }
                    CareInfoSection(kicker: "Evidence", title: "辨識依據", text: result.visualEvidence)
                    if !result.alternatives.isEmpty {
                        CareInfoSection(
                            kicker: "Alternatives",
                            title: "其他可能",
                            text: result.alternatives.map { MaterialType.displayName(for: $0) }.joined(separator: "、")
                        )
                    }
                    CareInfoSection(
                        kicker: "Limitations",
                        title: "照片無法確認的事",
                        text: result.limitations.map { "・\($0)" }.joined(separator: "\n")
                    )

                    SectionDivider()
                    Text("請確認材質").font(AppFonts.title)
                    Picker("確認方式", selection: $model.choice) {
                        ForEach(ConfirmChoice.allCases) { Text($0.rawValue.localized).tag(Optional($0)) }
                    }
                    .pickerStyle(.segmented)
                    if model.choice == .modify {
                        MaterialPicker(selection: $model.selectedMaterial, custom: $model.customMaterial)
                    }
                    if model.choice == .unsure {
                        Text("指南會以 AI 推測為基礎，並標示為未確認。")
                            .font(AppFonts.caption)
                    }

                    if let message = model.guideError { ErrorText(message: message) }
                    if model.isGenerating { LoadingView(message: "正在整理照護指南") }
                    PrimaryButton(
                        title: model.guideError == nil ? "Generate Care Guide" : "重試產生指南",
                        isLoading: model.isGenerating
                    ) {
                        Task { await model.generateGuide() }
                    }
                    .opacity(model.choice == nil ? 0.4 : 1)
                    .disabled(model.choice == nil)
                    if model.choice == nil {
                        Text("請先選擇上方的確認方式。").font(AppFonts.caption)
                    }
                }
                .padding(24)
                .disabled(model.isGenerating)
            }
        }
        .editorialBackground()
        .navigationTitle("Analysis")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func confidenceText(_ value: String) -> String {
        switch value {
        case "high": String(localized: "High（高）")
        case "medium": String(localized: "Medium（中）")
        default: String(localized: "Low（低）")
        }
    }
}
