import SwiftData
import SwiftUI

/// 打包清單內容：每日天氣、可勾選的衣物、建議補充與洗衣提示
struct TravelPackingDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @Bindable var list: TravelPackingList
    @Query private var garments: [Garment]
    @State private var isConfirmingDelete = false

    init(list: TravelPackingList) {
        self.list = list
        let uid = list.ownerUID
        _garments = Query(filter: #Predicate<Garment> { $0.ownerUID == uid })
    }

    private var garmentsByID: [UUID: Garment] {
        Dictionary(garments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                weatherSection
                itemsSection
                if !list.supplements.isEmpty { bulletSection(kicker: "To Buy", title: "建議補充", lines: list.supplements) }
                if !list.careTips.isEmpty { bulletSection(kicker: "Care", title: "洗衣與照護提示", lines: list.careTips) }
                Button("刪除這份清單", role: .destructive) { isConfirmingDelete = true }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(24)
        }
        .editorialBackground()
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("刪除這份打包清單？", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("刪除", role: .destructive) {
                context.delete(list)
                try? context.save()
                dismiss()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(list.dateRangeText).editorialLabel()
            Text(list.destination)
                .font(AppFonts.display)
                .fixedSize(horizontal: false, vertical: true)
            if let purpose = list.purpose {
                Text(purpose).font(AppFonts.caption).foregroundStyle(AppColors.taupeText)
            }
            Text(list.summary).font(AppFonts.body)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var weatherSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionDivider()
            Text("Weather").editorialLabel()
            Text("旅行天氣").font(AppFonts.headline)
            ForEach(list.days) { day in
                HStack(spacing: 12) {
                    Image(systemName: WeatherSymbol.name(for: day.code)).frame(width: 24)
                    Text(day.date.formatted(.dateTime.month().day().weekday())).font(AppFonts.body)
                    Spacer()
                    if day.isEstimate {
                        Text("估計").font(AppFonts.caption).foregroundStyle(AppColors.taupeText)
                    }
                    Text(day.temperatureText).font(AppFonts.body)
                }
                .accessibilityElement(children: .combine)
            }
            if let note = list.weatherNote {
                Label(note, systemImage: "info.circle")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
            }
        }
    }

    private var itemsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionDivider()
            Text("Packing").editorialLabel()
            Text("要帶的衣物").font(AppFonts.headline)
            Text("已打包 \(list.packedCount) / \(list.items.count) 件")
                .font(AppFonts.caption)
                .foregroundStyle(AppColors.taupeText)
            ForEach($list.items) { $item in
                Button {
                    item.packed.toggle()
                    try? context.save()
                } label: {
                    itemRow(item)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(item.packed ? .isSelected : [])
            }
        }
    }

    private func itemRow(_ item: PackingItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.packed ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .padding(.top, 2)
            GarmentImage(data: garmentsByID[item.garmentID]?.imageData)
                .frame(width: 48, height: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(AppFonts.body)
                    .strikethrough(item.packed)
                    .foregroundStyle(item.packed ? AppColors.taupeText : AppColors.charcoal)
                Text(item.category.localized).font(AppFonts.caption).foregroundStyle(AppColors.taupeText)
                if let note = item.careNote {
                    Label(note, systemImage: item.washableOnTrip ? "drop" : "exclamationmark.triangle")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                }
                if garmentsByID[item.garmentID] == nil {
                    Text("衣櫃中已找不到這件衣物").font(AppFonts.caption).foregroundStyle(AppColors.taupeText)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func bulletSection(kicker: String, title: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionDivider()
            Text(kicker).editorialLabel()
            Text(title.localized).font(AppFonts.headline)
            ForEach(lines, id: \.self) { line in
                Label(line, systemImage: "circle.fill")
                    .labelStyle(BulletLabelStyle())
                    .font(AppFonts.body)
            }
        }
    }
}

private struct BulletLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: "•")
            configuration.title
        }
    }
}
