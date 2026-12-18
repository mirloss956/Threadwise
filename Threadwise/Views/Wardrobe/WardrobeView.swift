import SwiftData
import SwiftUI

struct WardrobeView: View {
    let uid: String
    @Query private var garments: [Garment]
    @State private var model = WardrobeViewModel()
    @State private var isAdding = false

    init(uid: String) {
        self.uid = uid
        _garments = Query(
            filter: #Predicate<Garment> { $0.ownerUID == uid },
            sort: \Garment.createdAt,
            order: .reverse
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    EditorialHeader(title: "我的衣櫃", kicker: "Wardrobe", subtitle: "\(garments.count) 件衣物")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 20) {
                            categoryButton("全部", value: nil)
                            ForEach(Constants.categories, id: \.self) { categoryButton($0, value: $0) }
                        }
                    }
                    SectionDivider()
                    let visible = model.filter(garments)
                    if garments.isEmpty {
                        EmptyStateView(
                            title: "衣櫃是空的",
                            message: "新增第一件衣物，或到 Scan 分析布料。",
                            actionTitle: "新增衣物",
                            action: { isAdding = true }
                        )
                    } else if visible.isEmpty {
                        EmptyStateView(title: "沒有符合的衣物", message: "換個關鍵字或分類試試。")
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .top)], spacing: 24) {
                            ForEach(visible) { garment in
                                NavigationLink {
                                    GarmentDetailView(garment: garment)
                                } label: {
                                    GarmentCard(garment: garment)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(24)
            }
            .editorialBackground()
            .searchable(text: $model.searchText, prompt: "搜尋名稱、材質、顏色")
            .toolbar {
                Button("新增衣物", systemImage: "plus") { isAdding = true }
            }
            .sheet(isPresented: $isAdding) { AddGarmentView(uid: uid) }
        }
    }

    private func categoryButton(_ title: String, value: String?) -> some View {
        let selected = model.category == value
        return Button {
            model.category = value
        } label: {
            Text(title)
                .font(.system(.subheadline, weight: selected ? .bold : .regular))
                .underline(selected)
                .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
