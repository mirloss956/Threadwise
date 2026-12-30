import SwiftData
import SwiftUI
import TipKit

struct WardrobeView: View {
    let uid: String
    @Query private var garments: [Garment]
    @State private var model = WardrobeViewModel()
    @State private var isAdding = false
    @State private var isBatchImporting = false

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
            let visible = model.filter(garments)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 16) {
                        EditorialHeader(title: "我的衣櫃", kicker: "Wardrobe", subtitle: String(localized: "\(garments.count) 件衣物"))
                        TipView(WardrobeRackTip())

                        Picker("篩選方式", selection: $model.filterMode) {
                            ForEach(WardrobeFilterMode.allCases) { mode in
                                Text(mode.rawValue.localized).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 20) {
                                switch model.filterMode {
                                case .category:
                                    filterButton("全部", isSelected: model.category == nil) {
                                        model.category = nil
                                    }
                                    ForEach(Constants.categories, id: \.self) { value in
                                        filterButton(value, isSelected: model.category == value) {
                                            model.category = value
                                        }
                                    }
                                case .season:
                                    filterButton("全部", isSelected: model.season == nil) {
                                        model.season = nil
                                    }
                                    ForEach(WardrobeViewModel.seasonFilterOptions, id: \.self) { value in
                                        filterButton(value, isSelected: model.season == value) {
                                            model.season = value
                                        }
                                    }
                                }
                            }
                        }

                        SectionDivider()
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 24)

                    if garments.isEmpty {
                        EmptyStateView(
                            title: "衣櫃是空的",
                            message: "新增第一件衣物，或到 Scan 分析布料。",
                            actionTitle: "新增衣物",
                            action: { isAdding = true }
                        )
                        .padding(.horizontal, 24)
                    } else if visible.isEmpty {
                        EmptyStateView(title: "沒有符合的衣物", message: "換個篩選條件試試。")
                            .padding(.horizontal, 24)
                    } else {
                        WardrobeRackView(
                            garments: visible,
                            selectedGarmentID: $model.selectedGarmentID
                        )
                        .padding(.bottom, 24)
                    }
                }
            }
            .editorialBackground()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("新增衣物", systemImage: "plus") { isAdding = true }
                        Button("批次匯入", systemImage: "photo.stack") { isBatchImporting = true }
                    } label: {
                        Label("新增衣物", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $isAdding) { AddGarmentView(uid: uid) }
            .sheet(isPresented: $isBatchImporting) { BatchImportView(uid: uid) }
            .onChange(of: visible.map(\.id)) { _, visibleIDs in
                if let selectedID = model.selectedGarmentID, !visibleIDs.contains(selectedID) {
                    model.selectedGarmentID = nil
                }
            }
        }
    }

    private func filterButton(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.localized)
                .font(.system(.subheadline, weight: isSelected ? .bold : .regular))
                .underline(isSelected)
                .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
