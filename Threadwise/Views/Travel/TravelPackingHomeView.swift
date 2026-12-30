import SwiftData
import SwiftUI

/// 旅行打包清單的歷史列表：查看、新增、刪除
struct TravelPackingHomeView: View {
    @Environment(\.modelContext) private var context
    let uid: String
    @Query private var lists: [TravelPackingList]
    @State private var isCreating = false
    @State private var pending: TravelPackingList?
    @State private var opened: TravelPackingList?
    @State private var deleting: TravelPackingList?

    init(uid: String) {
        self.uid = uid
        _lists = Query(
            filter: #Predicate<TravelPackingList> { $0.ownerUID == uid },
            sort: \TravelPackingList.createdAt,
            order: .reverse
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                EditorialHeader(title: "旅行打包清單", kicker: "Travel", subtitle: "依目的地天氣與衣櫃，挑出要帶的衣物")
                PrimaryButton(title: "新增打包清單") { isCreating = true }
                if lists.isEmpty {
                    EmptyStateView(title: "尚無打包清單", message: "輸入目的地與日期，讓 AI 從衣櫃幫你挑衣服。")
                        .frame(maxWidth: .infinity)
                } else {
                    ForEach(lists) { list in
                        VStack(alignment: .leading, spacing: 0) {
                            SectionDivider()
                            NavigationLink {
                                TravelPackingDetailView(list: list)
                            } label: {
                                row(list)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("刪除", role: .destructive) { deleting = list }
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .editorialBackground()
        .navigationTitle("旅行打包清單")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isCreating, onDismiss: {
            // 等表單收起後再推到新清單，避免兩個轉場同時發生
            if let pending {
                opened = pending
                self.pending = nil
            }
        }) {
            NewTravelPackingView(uid: uid) { pending = $0 }
        }
        .navigationDestination(item: $opened) { TravelPackingDetailView(list: $0) }
        .confirmationDialog(
            "刪除這份打包清單？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("刪除", role: .destructive) {
                if let deleting {
                    context.delete(deleting)
                    try? context.save()
                }
                deleting = nil
            }
        }
    }

    private func row(_ list: TravelPackingList) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(list.dateRangeText).editorialLabel().padding(.top, 8)
            Text(list.destination).font(AppFonts.headline).multilineTextAlignment(.leading)
            Text("已打包 \(list.packedCount) / \(list.items.count) 件・\(list.dayCount) 天")
                .font(AppFonts.caption)
                .foregroundStyle(AppColors.taupeText)
        }
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
