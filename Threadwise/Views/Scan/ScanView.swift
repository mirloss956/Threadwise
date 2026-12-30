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
                        subtitle: "拍一張或選一張衣物或洗標的照片，也可以兩者都給。AI 會自己判斷類型與有沒有洗標。照片會上傳給 AI（Google Gemini）分析。"
                    )
                    TipView(ScanPhotoTip())

                    ScanPhotoSlot(
                        title: "衣物照片",
                        data: model.garmentImage,
                        onImageData: { model.setGarmentImage($0) },
                        onRemove: { model.removeGarmentImage() }
                    )
                    ScanPhotoSlot(
                        title: "洗標照片",
                        data: model.labelImage,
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
                    AnalysisView(model: model)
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
        }
    }
}
