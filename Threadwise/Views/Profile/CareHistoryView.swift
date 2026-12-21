import SwiftData
import SwiftUI

struct CareHistoryView: View {
    let uid: String
    @Query(sort: \CareRecord.date, order: .reverse) private var allRecords: [CareRecord]

    var body: some View {
        let records = allRecords.filter { $0.garment?.ownerUID == uid }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                EditorialHeader(title: "照護紀錄", kicker: "Care History")
                if records.isEmpty {
                    EmptyStateView(title: "尚無紀錄", message: "到衣物詳細頁新增第一筆照護紀錄。")
                        .frame(maxWidth: .infinity)
                } else {
                    ForEach(records) { CareRecordRow(record: $0, showsName: true) }
                }
            }
            .padding(24)
        }
        .editorialBackground()
    }
}

struct CareRecordRow: View {
    let record: CareRecord
    let showsName: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionDivider()
            Text(record.date.formatted(date: .abbreviated, time: .omitted)).editorialLabel()
                .padding(.top, 4)
            Text(showsName ? "\(record.garment?.name ?? String(localized: "衣物"))・\(record.localizedMethod)" : record.localizedMethod)
                .font(AppFonts.headline)
            if let note = record.note {
                Text(note).font(AppFonts.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
