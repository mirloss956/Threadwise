import SwiftData
import SwiftUI

struct OutfitDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let entry: OutfitEntry

    @State private var model = OutfitViewModel()
    @State private var isConfirmingDelete = false
    @State private var isDeleted = false
    @State private var isEditingTemp = false

    var body: some View {
        ScrollView {
            // 刪除後不可再讀取 model 屬性
            if !isDeleted { content.padding(24) }
        }
        .editorialBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("刪除", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
        }
        .confirmationDialog("刪除這天的穿搭？", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("刪除穿搭紀錄", role: .destructive) {
                isDeleted = true
                // 只刪紀錄，已收進衣櫃的衣物保留
                context.delete(entry)
                try? context.save()
                dismiss()
            }
        } message: {
            Text("已收進衣櫃的衣物不會被刪除。")
        }
        .sheet(isPresented: $isEditingTemp) { EditTemperatureView(entry: entry) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 20) {
            EditorialHeader(
                title: entry.date.formatted(.dateTime.month().day().weekday(.wide)),
                kicker: entry.date.formatted(.dateTime.year())
            )
            GarmentImage(data: entry.photoData)
                .aspectRatio(3 / 4, contentMode: .fit)

            HStack(spacing: 12) {
                Image(systemName: WeatherSymbol.name(for: entry.weatherCode))
                    .accessibilityHidden(true)
                if let text = entry.temperatureText {
                    Text(text).font(AppFonts.headline)
                    if entry.weatherIsManual { Text("手動輸入").editorialLabel() }
                } else {
                    Text("未記錄氣溫").font(AppFonts.caption).foregroundStyle(AppColors.taupeText)
                }
                Spacer()
                Button("修改氣溫") { isEditingTemp = true }
                    .font(AppFonts.caption)
            }
            if let note = entry.note { Text(note).font(AppFonts.body) }

            SectionDivider()
            Text("這套穿搭的衣物").font(AppFonts.title)
            garmentsSection
        }
    }

    @ViewBuilder
    private var garmentsSection: some View {
        switch entry.status {
        case .analyzing:
            LoadingView(message: "AI 正在辨識衣物並收進衣櫃")
        case .failed, .notStarted:
            if entry.status == .failed {
                ErrorText(message: "衣物辨識失敗，穿搭紀錄已保留。")
            }
            PrimaryButton(title: "重新辨識並收錄衣物") {
                Task { await model.analyze(entry, in: context) }
            }
        case .done:
            if entry.garments.isEmpty {
                Text("沒有辨識出衣物。照片請盡量完整、清楚地拍到全身。")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
            } else {
                Text("已自動收進衣櫃。材質是 AI 從照片推測的，請到衣物頁確認。")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 16, alignment: .top)], spacing: 24) {
                    ForEach(entry.garments) { garment in
                        NavigationLink {
                            GarmentDetailView(garment: garment)
                        } label: {
                            GarmentCard(garment: garment)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Button("重新辨識") { Task { await model.analyze(entry, in: context) } }
                .buttonStyle(SecondaryButtonStyle())
        }
    }
}

private struct EditTemperatureView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let entry: OutfitEntry
    @State private var high: String
    @State private var low: String

    init(entry: OutfitEntry) {
        self.entry = entry
        _high = State(initialValue: entry.tempMax.map { String(Int($0.rounded())) } ?? "")
        _low = State(initialValue: entry.tempMin.map { String(Int($0.rounded())) } ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("最高溫 °C", text: $high).keyboardType(.numbersAndPunctuation)
                TextField("最低溫 °C", text: $low).keyboardType(.numbersAndPunctuation)
            }
            .navigationTitle("修改氣溫")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        entry.tempMax = Double(high.trimmingCharacters(in: .whitespaces))
                        entry.tempMin = Double(low.trimmingCharacters(in: .whitespaces))
                        entry.weatherIsManual = true
                        try? context.save()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
