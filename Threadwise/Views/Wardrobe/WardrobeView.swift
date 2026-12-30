import SwiftData
import SwiftUI
import TipKit

struct WardrobeView: View {
    @Environment(\.modelContext) private var context
    let uid: String
    @Query private var garments: [Garment]
    @State private var model = WardrobeViewModel()
    @State private var isAdding = false
    @State private var isBatchImporting = false
    @State private var isSelecting = false
    @State private var checkedIDs: Set<UUID> = []
    @State private var isConfirmingBatchDelete = false
    @State private var isDeletingBatch = false
    @State private var deleteError: String?
    @State private var deletedCount: Int?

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
                        if isSelecting {
                            HStack(spacing: 12) {
                                Text(checkedIDs.isEmpty ? "請先選取衣物" : "已選 \(checkedIDs.count) 件")
                                    .font(AppFonts.caption)
                                    .foregroundStyle(AppColors.taupeText)
                                Spacer()
                                Button(role: .destructive) {
                                    isConfirmingBatchDelete = true
                                } label: {
                                    Label("刪除（\(checkedIDs.count)）", systemImage: "trash")
                                        .font(.system(.subheadline, weight: .semibold))
                                        .tracking(1)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 10)
                                        .foregroundStyle(AppColors.white)
                                        .background(checkedIDs.isEmpty || isDeletingBatch ? AppColors.stone : AppColors.rust)
                                }
                                .buttonStyle(.plain)
                                .disabled(checkedIDs.isEmpty || isDeletingBatch)
                            }
                        } else {
                            TipView(WardrobeRackTip())
                        }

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
                            selectedGarmentID: $model.selectedGarmentID,
                            isSelecting: isSelecting,
                            checkedIDs: $checkedIDs
                        )
                        .padding(.bottom, 24)
                    }
                }
            }
            .editorialBackground()
            .toolbar {
                if isSelecting {
                    ToolbarItem(placement: .topBarLeading) {
                        let allChecked = !visible.isEmpty && visible.allSatisfy { checkedIDs.contains($0.id) }
                        Button(allChecked ? "取消全選" : "全選") {
                            if allChecked {
                                checkedIDs.subtract(visible.map(\.id))
                            } else {
                                checkedIDs.formUnion(visible.map(\.id))
                            }
                        }
                        .disabled(visible.isEmpty || isDeletingBatch)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { exitSelection() }
                            .disabled(isDeletingBatch)
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("新增衣物", systemImage: "plus") { isAdding = true }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button("批次匯入", systemImage: "photo.stack") { isBatchImporting = true }
                            Button("選取", systemImage: "checkmark.circle") {
                                model.selectedGarmentID = nil
                                isSelecting = true
                            }
                            .disabled(garments.isEmpty)
                        } label: {
                            Label("更多", systemImage: "ellipsis.circle")
                        }
                    }
                }
            }
            .sheet(isPresented: $isAdding) { AddGarmentView(uid: uid) }
            .sheet(isPresented: $isBatchImporting) { BatchImportView(uid: uid) }
            .confirmationDialog(
                "刪除 \(checkedIDs.count) 件衣物？",
                isPresented: $isConfirmingBatchDelete,
                titleVisibility: .visible
            ) {
                Button("刪除衣物與所有紀錄", role: .destructive) { deleteChecked() }
            } message: {
                Text("這些衣物的照護指南、照護紀錄、洗標照片，以及與 OOTD 的連結都會一併刪除，且無法復原。")
            }
            .alert("刪除失敗，請重試。", isPresented: Binding(
                get: { deleteError != nil }, set: { if !$0 { deleteError = nil } }
            )) {
                Button("好") { deleteError = nil }
            }
            .overlay(alignment: .bottom) {
                if let deletedCount {
                    Text("已刪除 \(deletedCount) 件衣物")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(AppColors.charcoal)
                        .padding(.bottom, 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .onChange(of: garments.map(\.id)) { _, allIDs in
                checkedIDs.formIntersection(allIDs)
                if garments.isEmpty { isSelecting = false }
            }
            .onChange(of: visible.map(\.id)) { _, visibleIDs in
                if let selectedID = model.selectedGarmentID, !visibleIDs.contains(selectedID) {
                    model.selectedGarmentID = nil
                }
            }
        }
    }

    private func exitSelection() {
        isSelecting = false
        checkedIDs = []
    }

    private func deleteChecked() {
        let targets = garments.filter { checkedIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        isDeletingBatch = true
        do {
            try GarmentDeletion.delete(targets, in: context)
            model.selectedGarmentID = nil
            withAnimation { deletedCount = targets.count }
            exitSelection()
            Task {
                try? await Task.sleep(for: .seconds(2.5))
                withAnimation { deletedCount = nil }
            }
        } catch {
            deleteError = String(localized: "刪除失敗，請重試。")
        }
        isDeletingBatch = false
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
