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

/// 只拍了洗標：一次性判斷結果。洗標不會單獨存進衣櫃，要不要補拍衣服由使用者決定
struct LabelOnlyResultView: View {
    @Bindable var model: ScanViewModel

    var body: some View {
        ScrollView {
            if let result = model.analysis {
                VStack(alignment: .leading, spacing: 20) {
                    GarmentImage(data: model.previewImage).frame(height: 240)
                    EditorialHeader(
                        title: MaterialType.displayName(for: result.predictedMaterial),
                        kicker: "洗標判斷結果（AI 推測）"
                    )
                    Text("這張照片只有洗標。洗標不能單獨存進衣櫃，需要綁定在一件衣服上。")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                    if result.hasCareLabel {
                        CareInfoSection(kicker: "Care Label", title: "洗標內容", text: result.careLabelText)
                    } else {
                        ErrorText(message: "看不清楚洗標內容，建議對準洗標、補足光線後重拍。")
                    }
                    CareInfoSection(kicker: "Evidence", title: "辨識依據", text: result.visualEvidence)

                    SectionDivider()
                    Text("要拍衣服照片一起存進衣櫃嗎？").font(AppFonts.title)
                    Text("選「否」會丟掉這張照片，不會存任何東西。")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                    PrimaryButton(title: "是，拍衣服照片一起存") { model.continueWithGarment() }
                    Button("否，不存了") { model.reset() }
                        .buttonStyle(SecondaryButtonStyle())
                }
                .padding(24)
            }
        }
        .editorialBackground()
        .navigationTitle("Care Label")
        .navigationBarTitleDisplayMode(.inline)
    }
}
