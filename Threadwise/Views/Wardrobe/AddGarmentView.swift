import PhotosUI
import SwiftData
import SwiftUI

struct AddGarmentView: View {
    let uid: String

    var body: some View {
        GarmentForm(title: "新增衣物", uid: uid, garment: nil)
    }
}

/// 新增與編輯共用的表單
struct GarmentForm: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let title: String
    let uid: String
    let garment: Garment?

    @State private var photoItem: PhotosPickerItem?
    @State private var imageData: Data?
    @State private var name = ""
    @State private var category = Constants.categories[0]
    @State private var color = ""
    @State private var season = Constants.seasons[0]
    @State private var material: MaterialType = .unknown
    @State private var customMaterial = ""
    @State private var confirmed = false
    @State private var hasCareLabel = false
    @State private var careLabelText = ""
    @State private var notes = ""
    @State private var errorMessage: String?

    init(title: String, uid: String, garment: Garment?) {
        self.title = title
        self.uid = uid
        self.garment = garment
        guard let garment else { return }
        _imageData = State(initialValue: garment.imageData)
        _name = State(initialValue: garment.name)
        let normalizedCategory = garment.category == "裙裝" ? "裙子" : garment.category
        _category = State(initialValue: Constants.categories.contains(normalizedCategory) ? normalizedCategory : Constants.categories[0])
        _color = State(initialValue: garment.color ?? "")
        let normalizedSeason = garment.season.flatMap { Constants.seasons.contains($0) ? $0 : nil } ?? Constants.seasons[0]
        _season = State(initialValue: normalizedSeason)
        let type = MaterialType.classify(garment.material)
        _material = State(initialValue: type)
        _customMaterial = State(initialValue: type == .other ? (garment.material ?? "") : "")
        _confirmed = State(initialValue: garment.materialConfirmed)
        _hasCareLabel = State(initialValue: garment.hasCareLabel)
        _careLabelText = State(initialValue: garment.careLabelText ?? "")
        _notes = State(initialValue: garment.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("照片") {
                    if imageData != nil {
                        GarmentImage(data: imageData).frame(height: 220)
                    }
                    PhotosPicker(imageData == nil ? "從相簿選擇" : "更換照片", selection: $photoItem, matching: .images)
                }
                Section("基本資料") {
                    TextField("名稱（必填）", text: $name)
                    Picker("類型", selection: $category) {
                        ForEach(Constants.categories, id: \.self) { Text($0) }
                    }
                    TextField("顏色", text: $color)
                    Picker("季節", selection: $season) {
                        ForEach(Constants.seasons, id: \.self) { Text($0) }
                    }
                }
                Section("材質與洗標") {
                    MaterialPicker(selection: $material, custom: $customMaterial)
                    Toggle("我已確認此材質", isOn: $confirmed)
                        .disabled(material == .unknown)
                    Toggle("有洗標", isOn: $hasCareLabel)
                    if hasCareLabel {
                        TextField("洗標內容", text: $careLabelText, axis: .vertical)
                    }
                }
                Section("備註") {
                    TextField("備註", text: $notes, axis: .vertical)
                }
                if let errorMessage {
                    Section { ErrorText(message: errorMessage) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppColors.ivory)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存", action: save)
                }
            }
            .onChange(of: photoItem) {
                Task { await loadPhoto() }
            }
        }
    }

    private func loadPhoto() async {
        guard let photoItem else { return }
        do {
            imageData = try await ImageService.load(photoItem)
            errorMessage = nil
        } catch {
            errorMessage = ImageError.unreadable.errorDescription
        }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            errorMessage = "請輸入衣物名稱。"
            return
        }
        let custom = customMaterial.trimmingCharacters(in: .whitespaces)
        let materialValue = material == .other && !custom.isEmpty ? custom : material.rawValue

        let target = garment ?? Garment(ownerUID: uid, name: trimmed, category: category)
        if garment == nil { context.insert(target) }
        target.name = trimmed
        target.category = category
        target.imageData = imageData
        target.color = color.isEmpty ? nil : color
        target.season = season == Constants.seasons[0] ? nil : season
        target.material = materialValue
        target.materialConfirmed = confirmed && material != .unknown
        target.hasCareLabel = hasCareLabel
        target.careLabelText = hasCareLabel && !careLabelText.isEmpty ? careLabelText : nil
        target.notes = notes.isEmpty ? nil : notes
        target.updatedAt = .now

        do {
            try context.save()
            dismiss()
        } catch {
            context.rollback()
            errorMessage = "儲存失敗，輸入內容已保留，請重試。"
        }
    }
}
