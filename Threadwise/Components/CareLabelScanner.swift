import SwiftUI

/// 洗標掃描區塊：拍照或選照片，辨識文字與洗滌符號，使用者確認後才套用到洗標內容
struct CareLabelScanner: View {
    /// 使用者按下「套用」後回傳辨識結果，由呼叫端決定要帶入哪些欄位
    let onApply: (CareLabelResult) -> Void

    @State private var isScanning = false
    @State private var result: CareLabelResult?
    @State private var errorMessage: String?
    @State private var applied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PhotoSourcePicker(isLoading: $isScanning, onImageData: { data in
                await scan(data)
            }, onError: { message in
                errorMessage = message
            }) {
                HStack {
                    Image(systemName: "text.viewfinder")
                    Text("掃描洗標")
                    if isScanning { ProgressView() }
                }
            }
            Text("拍下洗標，AI 會辨識文字與洗滌符號。照片會上傳給 AI（Google Gemini）分析。")
                .font(AppFonts.caption)
                .foregroundStyle(AppColors.taupeText)

            if let errorMessage { ErrorText(message: errorMessage) }

            if let result {
                VStack(alignment: .leading, spacing: 8) {
                    Text("辨識結果").font(AppFonts.headline)
                    if !result.composition.isEmpty {
                        Text("成分：\(result.composition)").font(AppFonts.body)
                    }
                    ForEach(result.items) { item in
                        Text("\(item.categoryTitle)：\(item.meaning)").font(AppFonts.body)
                    }
                    if !result.warnings.isEmpty {
                        Text(result.warnings.map { "・\($0)" }.joined(separator: "\n"))
                            .font(AppFonts.caption)
                    }
                    Text("辨識結果可能有誤，請對照原始洗標確認後再套用。")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                    Button(LocalizedStringKey(applied ? "已套用到洗標內容" : "確認並套用到洗標內容")) {
                        onApply(result)
                        applied = true
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(applied)
                }
            }
        }
    }

    private func scan(_ data: Data) async {
        isScanning = true
        errorMessage = nil
        result = nil
        applied = false
        defer { isScanning = false }
        do {
            result = try await AppContainer.aiService.scanCareLabel(imageData: data)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
