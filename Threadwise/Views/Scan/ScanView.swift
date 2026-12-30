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
                        subtitle: "拍一張或選一張能看清楚紋理的布料近照。照片會上傳給 AI（Google Gemini）分析。"
                    )
                    TipView(ScanPhotoTip())

                    PhotoSourcePicker(onImageData: { data in
                        model.setImage(data)
                    }) {
                        ZStack {
                            GarmentImage(data: model.imageData)
                                .frame(height: 260)
                            Text(LocalizedStringKey(model.imageData == nil ? "拍照或從相簿選擇照片" : "更換照片"))
                                .font(AppFonts.headline)
                                .padding(12)
                                .background(AppColors.ivory)
                        }
                    }
                    .buttonStyle(.plain)

                    HStack {
                        Text("衣物類型")
                        Spacer()
                        Picker("衣物類型", selection: $model.category) {
                            ForEach(Constants.categories, id: \.self) { Text($0.localized) }
                        }
                    }
                    SectionDivider()
                    Toggle("這件衣物有洗標", isOn: $model.hasCareLabel)
                    if model.hasCareLabel {
                        TextField("輸入洗標上的材質或照護文字", text: $model.careLabelText, axis: .vertical)
                            .textFieldStyle(.roundedBorder)
                    }
                    CareLabelScanner { result in
                        model.applyCareLabel(result)
                    }
                    TextField("補充資訊（品牌、已知成分等，可不填）", text: $model.notes, axis: .vertical)
                        .textFieldStyle(.roundedBorder)

                    if let message = model.errorMessage { ErrorText(message: message) }
                    if model.isAnalyzing {
                        LoadingView(message: "正在分析布料，請稍候")
                    }
                    PrimaryButton(
                        title: model.errorMessage != nil && model.imageData != nil ? "重試分析" : "Analyze Fabric",
                        isLoading: model.isAnalyzing
                    ) {
                        Task { await model.analyze() }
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
                    AnalysisView(model: model)
                case .guide:
                    CareGuideView(model: model, uid: uid, onSaved: onSaved)
                }
            }
        }
    }
}
