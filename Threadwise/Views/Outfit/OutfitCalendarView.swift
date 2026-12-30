import SwiftData
import SwiftUI
import TipKit

struct OutfitCalendarView: View {
    let uid: String
    @Query private var entries: [OutfitEntry]
    @State private var month = Calendar.current.startOfMonth(for: .now)
    @State private var addingDate: DayTarget?
    @State private var recommendingDate: DayTarget?

    private let calendar = Calendar.current
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

    init(uid: String) {
        self.uid = uid
        _entries = Query(
            filter: #Predicate<OutfitEntry> { $0.ownerUID == uid },
            sort: \OutfitEntry.date
        )
    }

    private var entriesByDay: [Date: OutfitEntry] {
        Dictionary(entries.map { ($0.date, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var monthEntryCount: Int {
        entries.filter { calendar.isDate($0.date, equalTo: month, toGranularity: .month) }.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    EditorialHeader(
                        title: "穿搭月曆",
                        kicker: "今日穿搭",
                        subtitle: String(localized: "本月記錄 \(monthEntryCount) 天")
                    )
                    TipView(OutfitCalendarTip())
                    monthBar
                    SectionDivider()
                    weekdayRow
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                            if let day {
                                dayCell(day)
                            } else {
                                Color.clear.aspectRatio(9 / 16, contentMode: .fit)
                            }
                        }
                    }
                    if entries.isEmpty {
                        Text("點一下今天的格子，記錄第一套穿搭。AI 會比對照片中的衣服與你的衣櫃。")
                            .font(AppFonts.caption)
                            .foregroundStyle(AppColors.taupeText)
                    }
                }
                .padding(24)
            }
            .editorialBackground()
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("穿搭推薦", systemImage: "sparkles") { recommendingDate = DayTarget(date: .now) }
                    Button("記錄今天", systemImage: "plus") { addingDate = DayTarget(date: .now) }
                }
            }
            .sheet(item: $recommendingDate) { target in
                RecommendOutfitView(uid: uid, date: target.date)
            }
            .sheet(item: $addingDate) { target in
                AddOutfitView(uid: uid, date: target.date)
            }
            .navigationDestination(for: OutfitEntry.self) { OutfitDetailView(entry: $0) }
        }
    }

    // MARK: - 月份列

    private var monthBar: some View {
        HStack {
            Button("上個月", systemImage: "chevron.left") { shift(-1) }
                .labelStyle(.iconOnly)
            Spacer()
            Text(month.formatted(.dateTime.year().month(.wide)))
                .font(AppFonts.title)
            Spacer()
            Button("下個月", systemImage: "chevron.right") { shift(1) }
                .labelStyle(.iconOnly)
        }
        .padding(.vertical, 4)
    }

    private func shift(_ value: Int) {
        if let next = calendar.date(byAdding: .month, value: value, to: month) { month = next }
    }

    private var weekdayRow: some View {
        LazyVGrid(columns: columns, spacing: 4) {
            ForEach(calendar.veryShortStandaloneWeekdaySymbolsStartingFirstWeekday, id: \.self) { symbol in
                Text(symbol).editorialLabel().frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: - 格子

    /// 月初前補 nil 對齊星期
    private var days: [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let weekday = calendar.component(.weekday, from: month)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: leading)
            + range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
    }

    @ViewBuilder
    private func dayCell(_ day: Date) -> some View {
        let entry = entriesByDay[day]
        let isToday = calendar.isDateInToday(day)
        let isFuture = day > calendar.startOfDay(for: .now)
        let number = calendar.component(.day, from: day)

        if let entry {
            NavigationLink(value: entry) {
                cell(number: number, entry: entry, isToday: isToday)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibility(day, entry))
        } else {
            Button {
                addingDate = DayTarget(date: day)
            } label: {
                cell(number: number, entry: nil, isToday: isToday)
            }
            .buttonStyle(.plain)
            .disabled(isFuture)
            .opacity(isFuture ? 0.4 : 1)
            .accessibilityLabel("\(day.formatted(date: .long, time: .omitted))，尚無紀錄，點兩下新增")
        }
    }

    private func cell(number: Int, entry: OutfitEntry?, isToday: Bool) -> some View {
        VStack(spacing: 2) {
            ZStack(alignment: .topLeading) {
                if let entry, entry.photoData != nil {
                    PersonFitImage(data: entry.displayPhotoData, personRect: entry.displayPersonRect)
                } else if let entry, let image = entry.linkedGarments?.first(where: { $0.imageData != nil })?.imageData {
                    GarmentImage(data: image)
                } else {
                    Rectangle().fill(AppColors.white)
                }
                Text("\(number)")
                    .font(.system(.caption2, weight: .semibold))
                    .padding(3)
                    .background(hasImage(entry) ? AppColors.ivory.opacity(0.85) : Color.clear)
                    .padding(2)
            }
            .aspectRatio(9 / 16, contentMode: .fit)
            .overlay(Rectangle().stroke(isToday ? AppColors.charcoal : AppColors.stone, lineWidth: isToday ? 2 : 1))
            // 沒有氣溫時保留空間，格子高度才一致
            Text(entry?.shortTemperatureText ?? " ")
                .font(.system(.caption2))
                .foregroundStyle(AppColors.taupeText)
        }
        .contentShape(Rectangle())
    }

    private func hasImage(_ entry: OutfitEntry?) -> Bool {
        guard let entry else { return false }
        return entry.photoData != nil || (entry.linkedGarments ?? []).contains { $0.imageData != nil }
    }

    private func accessibility(_ day: Date, _ entry: OutfitEntry) -> String {
        var text = String(localized: "\(day.formatted(date: .long, time: .omitted))，有穿搭紀錄")
        if let temp = entry.temperatureText { text += String(localized: "，氣溫 \(temp)") }
        return text
    }
}

struct DayTarget: Identifiable {
    let id = UUID()
    let date: Date
}

extension Calendar {
    func startOfMonth(for date: Date) -> Date {
        self.date(from: dateComponents([.year, .month], from: date)) ?? date
    }

    /// 依系統週起始日排序的星期縮寫
    var veryShortStandaloneWeekdaySymbolsStartingFirstWeekday: [String] {
        let symbols = veryShortStandaloneWeekdaySymbols
        let offset = firstWeekday - 1
        return Array(symbols[offset...] + symbols[..<offset])
    }
}
