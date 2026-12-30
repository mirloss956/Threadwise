import PhotosUI
import SwiftUI
import TipKit

struct ScanView: View {
    let uid: String
    let onSaved: () -> Void
    @State private var model = ScanViewModel()

    var body: some View {
        NavigationStack(path: $model.path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    EditorialHeader(
                        title: "看懂你的布料",
                        kicker: "Scan",
                        subtitle: "要存進衣櫃一定要有衣物照片；有洗標的衣物請兩張都給，洗標會綁定在衣物詳情頁。也可以只拍洗標做一次性判斷，但不會被儲存。照片會上傳給 AI（Google Gemini）分析。"
                    )
                    TipView(ScanPhotoTip())

                    ScanPhotoSlot(
                        title: "衣物照片",
                        data: model.garmentImage,
                        hint: model.garmentSlotHint,
                        onImageData: { model.setGarmentImage($0) },
                        onRemove: { model.removeGarmentImage() }
                    )
                    Toggle("有洗標", isOn: Binding(
                        get: { model.effectiveHasLabel },
                        set: { model.setHasLabelPhoto($0) }
                    ))
                    .font(AppFonts.headline)
                    Text("打開後，衣物與洗標照片都要有才能分析。兩張都有時會自動視為有洗標；關閉開關會移除洗標照片。")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                    if model.showsLabelCarriedNotice {
                        Text("洗標照片已帶入，請再拍或選衣物照片，洗標會綁定在這件衣物上。")
                            .font(AppFonts.caption)
                            .foregroundStyle(AppColors.taupeText)
                    }
                    ScanPhotoSlot(
                        title: "洗標照片",
                        data: model.labelImage,
                        hint: model.labelSlotHint,
                        onImageData: { model.setLabelImage($0) },
                        onRemove: { model.removeLabelImage() }
                    )

                    if let message = model.errorMessage { ErrorText(message: message) }
                    if model.isAnalyzing {
                        LoadingView(message: "正在分析布料，請稍候")
                    }
                    PrimaryButton(
                        title: model.errorMessage != nil && model.canAnalyze ? "重試分析" : "Analyze Fabric",
                        isLoading: model.isAnalyzing
                    ) {
                        Task { await model.analyze() }
                    }
                    .opacity(model.canAnalyze ? 1 : 0.4)
                    .disabled(!model.canAnalyze)
                    if let hint = model.missingPhotoHint {
                        Text(hint)
                            .font(AppFonts.caption)
                            .foregroundStyle(AppColors.taupeText)
                    }
                    if model.analysis != nil {
                        Button("回到上次分析結果") { model.path = [.analysis] }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
                .padding(24)
                .disabled(model.isAnalyzing)
            }
            .scrollDismissesKeyboard(.interactively)
            .editorialBackground()
            .navigationDestination(for: ScanStep.self) { step in
                switch step {
                case .analysis:
                    if model.isLabelOnlyResult {
                        LabelOnlyResultView(model: model)
                    } else {
                        AnalysisView(model: model)
                    }
                case .guide:
                    CareGuideView(model: model, uid: uid, onSaved: onSaved)
                }
            }
        }
    }
}

/// 一個可選的照片欄位：拍照或選照片，已選時可更換或移除
private struct ScanPhotoSlot: View {
    let title: LocalizedStringKey
    let data: Data?
    var hint: String?
    let onImageData: (Data) -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(AppFonts.headline)
                Spacer()
                if data != nil {
                    Button("移除照片", action: onRemove)
                        .font(AppFonts.caption)
                }
            }
            PhotoSourcePicker(onImageData: { onImageData($0) }) {
                ZStack {
                    GarmentImage(data: data)
                        .frame(height: data == nil ? 120 : 220)
                    Text(LocalizedStringKey(data == nil ? "拍照或從相簿選擇照片" : "更換照片"))
                        .font(AppFonts.headline)
                        .padding(12)
                        .background(AppColors.ivory)
                }
            }
            .buttonStyle(.plain)
            if let hint {
                Text(hint)
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
            }
        }
    }
}
