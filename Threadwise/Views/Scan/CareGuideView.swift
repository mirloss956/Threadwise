import SwiftData
import SwiftUI

struct CareGuideView: View {
    @Environment(\.modelContext) private var context
    @Bindable var model: ScanViewModel
    let uid: String
    let onSaved: () -> Void

    @State private var errorMessage: String?

    var body: some View {
        ScrollView {
            if let guide = model.guide {
                VStack(alignment: .leading, spacing: 20) {
                    EditorialHeader(title: "Care Guide", kicker: "照護指南")
                    MaterialTag(material: model.finalMaterial, confirmed: model.isMaterialConfirmed)
                    CareGuideContent(guide: guide)

                    SectionDivider()
                    Text("存入衣櫃").font(AppFonts.title)
                    Text("以下基本資料由 AI 依照片推測並自動帶入，請確認或修改後再存。無法判斷的欄位會留空。")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                    TextField("衣物名稱（必填）", text: $model.name)
                        .textFieldStyle(.roundedBorder)
                    Picker("類別", selection: $model.category) {
                        ForEach(Constants.categories, id: \.self) { Text($0.localized).tag($0) }
                    }
                    TextField("顏色", text: $model.color)
                        .textFieldStyle(.roundedBorder)
                    Picker("季節", selection: $model.season) {
                        ForEach(Constants.seasons, id: \.self) { Text($0.localized) }
                    }
                    .pickerStyle(.segmented)
                    if let errorMessage { ErrorText(message: errorMessage) }
                    PrimaryButton(title: "Save to Wardrobe", action: save)
                }
                .padding(24)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .editorialBackground()
        .navigationBarTitleDisplayMode(.inline)
    }

    private func save() {
        let trimmed = model.name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            errorMessage = String(localized: "請輸入衣物名稱。")
            return
        }
        do {
            try model.save(uid: uid, context: context)
            model.reset()
            onSaved()
        } catch {
            errorMessage = String(localized: "儲存失敗，輸入內容已保留，請重試。")
        }
    }
}
