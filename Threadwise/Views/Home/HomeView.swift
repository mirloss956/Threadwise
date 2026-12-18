import SwiftData
import SwiftUI

struct HomeView: View {
    let uid: String
    @Binding var tab: AppTab
    @Query private var garments: [Garment]

    init(uid: String, tab: Binding<AppTab>) {
        self.uid = uid
        _tab = tab
        _garments = Query(
            filter: #Predicate<Garment> { $0.ownerUID == uid },
            sort: \Garment.createdAt,
            order: .reverse
        )
    }

    private var recentRecords: [CareRecord] {
        Array(garments.flatMap(\.records).sorted { $0.date > $1.date }.prefix(3))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    EditorialHeader(title: "Care begins with knowing.", kicker: "Threadwise")
                    WeaveArtwork().frame(height: 280)
                    PrimaryButton(title: "Scan a garment") { tab = .scan }

                    SectionDivider()
                    Text("最近新增").font(AppFonts.title)
                    if garments.isEmpty {
                        Text("衣櫃還是空的，從掃描第一件衣物開始。")
                            .font(AppFonts.caption)
                            .foregroundStyle(AppColors.taupeText)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 16) {
                                ForEach(garments.prefix(6)) { garment in
                                    NavigationLink {
                                        GarmentDetailView(garment: garment)
                                    } label: {
                                        GarmentCard(garment: garment).frame(width: 150)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    SectionDivider()
                    Text("最近照護").font(AppFonts.title)
                    if recentRecords.isEmpty {
                        Text("尚無照護紀錄。")
                            .font(AppFonts.caption)
                            .foregroundStyle(AppColors.taupeText)
                    } else {
                        ForEach(recentRecords) { CareRecordRow(record: $0, showsName: true) }
                    }
                }
                .padding(24)
            }
            .editorialBackground()
        }
    }
}
