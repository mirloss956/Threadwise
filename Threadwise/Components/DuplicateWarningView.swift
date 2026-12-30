import SwiftUI

/// 存入前的重複提醒：列出衣櫃中最像的 1–3 件供比對，由使用者決定仍要新增或取消，也可以先查看該件。
/// 只是提醒，不會擅自合併或阻擋。
struct DuplicateWarningView: View {
    let matches: [DuplicateMatch]
    let onAddAnyway: () -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("衣櫃裡好像已有類似的衣服")
                        .font(AppFonts.title)
                    Text(LocalizedStringKey(hasSamePhoto
                         ? "衣櫃裡已經有這張照片的衣物。確認不是重複新增後，再決定要不要新增。"
                         : "以下是衣櫃中最像的衣物，請比對看看是不是同一件。"))
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                    ForEach(matches) { match in
                        row(match)
                    }
                    PrimaryButton(title: "仍要新增", action: onAddAnyway)
                    Button("取消", action: onCancel)
                        .buttonStyle(SecondaryButtonStyle())
                }
                .padding(24)
            }
            .editorialBackground()
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }

    private var hasSamePhoto: Bool { matches.contains { $0.reason == .samePhoto } }

    private func row(_ match: DuplicateMatch) -> some View {
        let garment = match.garment
        return HStack(spacing: 12) {
            GarmentImage(data: garment.imageData)
                .frame(width: 72, height: 90)
            VStack(alignment: .leading, spacing: 4) {
                Text(garment.name).font(AppFonts.headline).lineLimit(2)
                Text([garment.category.localized, garment.color].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "・"))
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
                if match.reason == .samePhoto {
                    Label("相同的照片", systemImage: "doc.on.doc").font(AppFonts.caption)
                }
                NavigationLink {
                    GarmentDetailView(garment: garment)
                } label: {
                    Text("查看該件").font(AppFonts.caption).underline()
                }
            }
            Spacer(minLength: 0)
        }
    }
}

extension View {
    /// 有疑似重複時跳出提醒；使用者選「仍要新增」才呼叫 onAddAnyway，取消或下拉關閉則不新增
    func duplicateWarning(matches: Binding<[DuplicateMatch]>, onAddAnyway: @escaping () -> Void) -> some View {
        sheet(isPresented: Binding(
            get: { !matches.wrappedValue.isEmpty },
            set: { if !$0 { matches.wrappedValue = [] } }
        )) {
            DuplicateWarningView(
                matches: matches.wrappedValue,
                onAddAnyway: {
                    matches.wrappedValue = []
                    onAddAnyway()
                },
                onCancel: { matches.wrappedValue = [] }
            )
        }
    }
}
