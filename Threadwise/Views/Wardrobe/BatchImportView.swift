import PhotosUI
import SwiftData
import SwiftUI

/// 批次匯入衣物：一次選多張照片，AI 逐張辨識後列成清單，確認或編輯後一次存入衣櫃
struct BatchImportView: View {
    let uid: String

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var garments: [Garment]
    @State private var model = BatchImportViewModel()
    @State private var pickerSelection: [PhotosPickerItem] = []
    @State private var editingID: UUID?
    @State private var confirmLeave = false
    @State private var reviewMatches: [DuplicateMatch] = []
    @State private var reviewItemID: UUID?

    init(uid: String) {
        self.uid = uid
        _garments = Query(filter: #Predicate<Garment> { $0.ownerUID == uid })
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.items.isEmpty {
                    emptyState
                } else {
                    list
                }
            }
            .editorialBackground()
            .navigationTitle("批次匯入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { requestLeave() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存 (\(model.savableItems.count))") { save() }
                        .disabled(model.savableItems.isEmpty || model.isWorking)
                }
            }
            .sheet(item: Binding(
                get: { editingID.map { IdentifiedID(id: $0) } },
                set: { editingID = $0?.id }
            )) { identified in
                BatchItemEditView(model: model, itemID: identified.id)
            }
            .confirmationDialog("放棄這次匯入？", isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("放棄並離開", role: .destructive) { leave() }
                Button("繼續編輯", role: .cancel) {}
            } message: {
                Text("尚未儲存的照片與辨識結果會被捨棄。")
            }
        }
        .duplicateWarning(matches: $reviewMatches) {
            if let id = reviewItemID { model.importAnyway(id) }
        }
        .interactiveDismissDisabled(model.hasUnsavedWork)
        .onDisappear { model.cancelAll() }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            EmptyStateView(
                title: "一次匯入多件衣物",
                message: "每張照片只能是一件衣物。洗標請改用 Scan 單獨掃描並綁定衣服。AI 會自動辨識，你可以逐件確認後再一起存入衣櫃。"
            )
            picker(label: "從相簿選擇照片")
            Text("最多 \(BatchImportViewModel.maxPhotos) 張")
                .font(AppFonts.caption)
                .foregroundStyle(AppColors.taupeText)
        }
        .padding(24)
    }

    private var list: some View {
        List {
            Section {
                if model.isOffline {
                    Label("目前沒有網路，無法辨識。連線後可重試失敗的項目。", systemImage: "wifi.slash")
                        .font(AppFonts.caption)
                }
                if model.isWorking {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: Double(model.finishedCount), total: Double(max(model.total, 1)))
                        Text("辨識中 \(model.finishedCount) / \(model.total)")
                            .font(AppFonts.caption)
                            .foregroundStyle(AppColors.taupeText)
                    }
                }
                if model.failedCount > 0 {
                    Button("重試全部失敗的項目（\(model.failedCount)）") { model.retryAllFailed() }
                        .disabled(model.isOffline)
                }
                if let error = model.saveError {
                    ErrorText(message: error)
                }
                Text("AI 辨識的材質只是依照片推測，請在每件衣物的編輯頁自行確認。")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
            }
            Section {
                ForEach(model.items) { item in
                    row(item)
                }
                .onDelete { offsets in
                    offsets.map { model.items[$0].id }.forEach(model.remove)
                }
            }
            if model.remainingSlots > 0 {
                Section {
                    picker(label: "再加入照片（還可加 \(model.remainingSlots) 張）")
                }
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func picker(label: LocalizedStringKey) -> some View {
        PhotosPicker(
            selection: $pickerSelection,
            maxSelectionCount: max(1, model.remainingSlots),
            matching: .images
        ) {
            Label(label, systemImage: "photo.on.rectangle.angled")
        }
        .disabled(model.remainingSlots == 0)
        .onChange(of: pickerSelection) { _, selected in
            guard !selected.isEmpty else { return }
            model.add(selected, existingGarments: garments)
            pickerSelection = []
        }
    }

    @ViewBuilder
    private func row(_ item: BatchImportViewModel.Item) -> some View {
        HStack(spacing: 12) {
            thumbnail(item)
            VStack(alignment: .leading, spacing: 4) {
                switch item.status {
                case .loading:
                    statusLine("正在讀取照片…", progress: true)
                case .queued:
                    statusLine("等待辨識…", progress: true)
                case .analyzing:
                    statusLine("AI 辨識中…", progress: true)
                case .ready:
                    if item.isCheckingSimilar {
                        statusLine("檢查衣櫃是否已有類似的衣服…", progress: true)
                    }
                    Text(item.name.isEmpty ? String(localized: "未命名") : item.name)
                        .font(AppFonts.headline)
                        .lineLimit(2)
                    Text(summary(item))
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                        .lineLimit(2)
                case .failed(let message):
                    ErrorText(message: message)
                    Button("重試") { model.retry(item.id) }
                        .font(AppFonts.caption)
                        .buttonStyle(.borderless)
                        .disabled(model.isOffline)
                case .labelOnly:
                    Label("這是洗標，請單獨用 Scan 掃描並綁定衣服", systemImage: "tag")
                        .font(AppFonts.caption)
                    Text("預設不匯入")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                case .duplicate(let kind):
                    Label(
                        LocalizedStringKey(duplicateMessage(kind)),
                        systemImage: "doc.on.doc"
                    )
                    .font(AppFonts.caption)
                    if kind == .similar {
                        Text(item.similar.map(\.garment.name).joined(separator: "、"))
                            .font(AppFonts.caption)
                            .foregroundStyle(AppColors.taupeText)
                            .lineLimit(2)
                        Button("查看類似的衣服") {
                            reviewItemID = item.id
                            reviewMatches = item.similar
                        }
                        .font(AppFonts.caption)
                        .buttonStyle(.borderless)
                    }
                    Text("預設不匯入")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                    Button("仍要匯入") { model.importAnyway(item.id) }
                        .font(AppFonts.caption)
                        .buttonStyle(.borderless)
                }
            }
            Spacer(minLength: 0)
            if case .ready = item.status {
                Image(systemName: "chevron.right")
                    .font(.footnote)
                    .foregroundStyle(AppColors.taupeText)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if case .ready = item.status { editingID = item.id }
        }
    }

    private func duplicateMessage(_ kind: BatchImportViewModel.DuplicateKind) -> String {
        switch kind {
        case .inWardrobe: "衣櫃裡已有這張照片"
        case .inBatch: "這張照片與清單中的另一張重複"
        case .similar: "衣櫃裡好像已有類似的衣服"
        }
    }

    private func statusLine(_ text: LocalizedStringKey, progress: Bool) -> some View {
        HStack(spacing: 8) {
            if progress { ProgressView() }
            Text(text).font(AppFonts.caption).foregroundStyle(AppColors.taupeText)
        }
    }

    private func thumbnail(_ item: BatchImportViewModel.Item) -> some View {
        Group {
            if let image = item.thumbnail {
                Color.clear.overlay(Image(uiImage: image).resizable().scaledToFill()).clipped()
            } else {
                Rectangle().fill(AppColors.stone)
            }
        }
        .frame(width: 56, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func summary(_ item: BatchImportViewModel.Item) -> String {
        var parts = [item.category.localized]
        if !item.color.isEmpty { parts.append(item.color) }
        parts.append(MaterialType.displayName(for: item.material == .other ? item.customMaterial : item.material.rawValue))
        parts.append(item.materialConfirmed ? String(localized: "材質已確認") : String(localized: "材質待確認"))
        return parts.joined(separator: " · ")
    }

    private func requestLeave() {
        if model.hasUnsavedWork { confirmLeave = true } else { leave() }
    }

    private func leave() {
        model.cancelAll()
        dismiss()
    }

    private func save() {
        if model.save(uid: uid, context: context) { dismiss() }
    }
}

private struct IdentifiedID: Identifiable { let id: UUID }

/// 單件確認與編輯；材質確認要使用者自己勾選
private struct BatchItemEditView: View {
    @Bindable var model: BatchImportViewModel
    let itemID: UUID
    @Environment(\.dismiss) private var dismiss

    private var index: Int? { model.items.firstIndex { $0.id == itemID } }

    var body: some View {
        NavigationStack {
            if let index {
                Form {
                    Section("照片") {
                        GarmentImage(data: model.items[index].imageData).frame(height: 220)
                    }
                    Section("基本資料") {
                        TextField("名稱（必填）", text: $model.items[index].name)
                        Picker("類型", selection: $model.items[index].category) {
                            ForEach(Constants.categories, id: \.self) { Text($0.localized) }
                        }
                        TextField("顏色", text: $model.items[index].color)
                        Picker("季節", selection: $model.items[index].season) {
                            ForEach(Constants.seasons, id: \.self) { Text($0.localized) }
                        }
                    }
                    Section {
                        MaterialPicker(selection: $model.items[index].material, custom: $model.items[index].customMaterial)
                        Toggle("我已確認此材質", isOn: $model.items[index].materialConfirmed)
                            .disabled(model.items[index].material == .unknown)
                        Toggle("有洗標", isOn: $model.items[index].hasCareLabel)
                        if model.items[index].hasCareLabel {
                            TextField("洗標內容", text: $model.items[index].careLabelText, axis: .vertical)
                        }
                    } header: {
                        Text("材質與洗標")
                    } footer: {
                        Text("材質由 AI 依照片推測，請確認後再勾選。")
                    }
                    Section {
                        Button("從匯入清單移除", role: .destructive) {
                            model.remove(itemID)
                            dismiss()
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(AppColors.ivory)
                .navigationTitle("確認衣物")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
                .onChange(of: model.items[index].material) { _, newValue in
                    if newValue == .unknown { model.items[index].materialConfirmed = false }
                }
            }
        }
    }
}
