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
                context.delete(entry)
                try? context.save()
                dismiss()
            }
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
                .aspectRatio(9 / 16, contentMode: .fit)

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
            if let place = entry.locationText {
                Label(place, systemImage: "mappin.and.ellipse")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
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
            LoadingView(message: "AI 正在辨識衣物")
        case .failed, .notStarted:
            if entry.status == .failed {
                ErrorText(message: "衣物辨識失敗，穿搭紀錄已保留。")
            }
            PrimaryButton(title: "重新辨識衣物") {
                Task { await model.analyze(entry, in: context) }
            }
        case .done:
            if entry.detectedGarments.isEmpty {
                Text("沒有辨識出衣物。照片請盡量完整、清楚地拍到全身。")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
            } else {
                Text("以下是從照片截出的衣物，僅供預覽，不會收進衣櫃。")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 16, alignment: .top)], spacing: 24) {
                    ForEach(entry.detectedGarments) { garment in
                        VStack(alignment: .leading, spacing: 6) {
                            GarmentImage(data: garment.imageData)
                                .aspectRatio(3 / 4, contentMode: .fit)
                            Text(garment.name)
                                .font(AppFonts.headline)
                                .lineLimit(2)
                            Text(garment.color)
                                .font(AppFonts.caption)
                                .foregroundStyle(AppColors.taupeText)
                                .lineLimit(2)
                        }
                        .multilineTextAlignment(.leading)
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
    @State private var place: String

    init(entry: OutfitEntry) {
        self.entry = entry
        _high = State(initialValue: entry.tempMax.map { String(Int($0.rounded())) } ?? "")
        _low = State(initialValue: entry.tempMin.map { String(Int($0.rounded())) } ?? "")
        _place = State(initialValue: entry.locationText ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("最高溫 °C", text: $high).keyboardType(.numbersAndPunctuation)
                TextField("最低溫 °C", text: $low).keyboardType(.numbersAndPunctuation)
                TextField("氣溫地點（選填）", text: $place)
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
                        let trimmed = place.trimmingCharacters(in: .whitespacesAndNewlines)
                        // 沒改動預設地點就維持預設標記，否則視為手動輸入
                        if !(entry.locationIsDefault == true && trimmed == entry.locationText) {
                            entry.locationName = trimmed.isEmpty ? nil : trimmed
                            entry.locationIsDefault = nil
                        }
                        try? context.save()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
