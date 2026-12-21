import SwiftData
import SwiftUI

struct CareGuideView: View {
    @Environment(\.modelContext) private var context
    let model: ScanViewModel
    let uid: String
    let onSaved: () -> Void

    @State private var name = ""
    @State private var color = ""
    @State private var season = Constants.seasons[0]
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
                    TextField("衣物名稱（必填）", text: $name)
                        .textFieldStyle(.roundedBorder)
                    TextField("顏色", text: $color)
                        .textFieldStyle(.roundedBorder)
                    Picker("季節", selection: $season) {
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
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            errorMessage = String(localized: "請輸入衣物名稱。")
            return
        }
        do {
            try model.save(name: trimmed, color: color, season: season, uid: uid, context: context)
            model.reset()
            onSaved()
        } catch {
            errorMessage = String(localized: "儲存失敗，輸入內容已保留，請重試。")
        }
    }
}
