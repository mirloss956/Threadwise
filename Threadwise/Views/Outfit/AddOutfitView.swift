import PhotosUI
import SwiftData
import SwiftUI

struct AddOutfitView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let uid: String
    @State private var date: Date
    @State private var photoItem: PhotosPickerItem?
    @State private var photoData: Data?
    @State private var note = ""
    @State private var tempMax = ""
    @State private var tempMin = ""
    @State private var autoMax = ""
    @State private var autoMin = ""
    @State private var weatherCode: Int?
    @State private var model = OutfitViewModel()
    @State private var errorMessage: String?
    @State private var isLoadingPhoto = false

    init(uid: String, date: Date) {
        self.uid = uid
        _date = State(initialValue: Calendar.current.startOfDay(for: date))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("全身照") {
                    if photoData != nil {
                        GarmentImage(data: photoData).aspectRatio(9 / 16, contentMode: .fit)
                    }
                    PhotosPicker(photoData == nil ? "從相簿選擇" : "更換照片", selection: $photoItem, matching: .images)
                    if isLoadingPhoto { LoadingView(message: "讀取照片中") }
                    Text("儲存後 AI 會辨識並自動截出照片中的衣服，僅供預覽。")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                }
                Section("日期與氣溫") {
                    DatePicker("日期", selection: $date, in: ...Date.now, displayedComponents: .date)
                    HStack {
                        TextField("最高溫 °C", text: $tempMax).keyboardType(.numbersAndPunctuation)
                        TextField("最低溫 °C", text: $tempMin).keyboardType(.numbersAndPunctuation)
                    }
                    Button {
                        Task { await autoFillWeather() }
                    } label: {
                        if model.isFetchingWeather {
                            ProgressView()
                        } else {
                            Label("自動取得當天氣溫", systemImage: "location")
                        }
                    }
                    .disabled(model.isFetchingWeather)
                    if let message = model.weatherMessage { ErrorText(message: message) }
                }
                Section("備註") {
                    TextField("今天的心情或場合（選填）", text: $note, axis: .vertical)
                }
                if let errorMessage { Section { ErrorText(message: errorMessage) } }
            }
            .scrollContentBackground(.hidden)
            .background(AppColors.ivory)
            .navigationTitle("記錄穿搭")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") { save() }.disabled(photoData == nil || isLoadingPhoto)
                }
            }
            .task { await autoFillWeather() }
            .onChange(of: date) { Task { await autoFillWeather() } }
            .onChange(of: photoItem) { _, item in Task { await loadPhoto(item) } }
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        isLoadingPhoto = true
        defer { isLoadingPhoto = false }
        do {
            photoData = try await ImageService.load(item)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 使用者手動改過的氣溫，不會被自動結果覆蓋
    private func autoFillWeather() async {
        guard !manualEdited, let weather = await model.fetchWeather(for: date) else { return }
        autoMax = String(Int(weather.tempMax.rounded()))
        autoMin = String(Int(weather.tempMin.rounded()))
        tempMax = autoMax
        tempMin = autoMin
        weatherCode = weather.code
    }

    /// 欄位內容和最後一次自動結果不同，就是使用者手動改過
    private var manualEdited: Bool { tempMax != autoMax || tempMin != autoMin }

    private func save() {
        guard let photoData else { return }
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = OutfitEntry(ownerUID: uid, date: date, photoData: photoData, note: trimmedNote.isEmpty ? nil : trimmedNote)
        entry.tempMax = Double(tempMax.trimmingCharacters(in: .whitespaces))
        entry.tempMin = Double(tempMin.trimmingCharacters(in: .whitespaces))
        entry.weatherCode = weatherCode
        entry.weatherIsManual = manualEdited

        // 一天一筆：同一天再記錄就覆蓋舊的照片與設定，衣物關聯重新分析
        let day = entry.date
        let ownerUID = uid
        let existing = (try? context.fetch(
            FetchDescriptor<OutfitEntry>(predicate: #Predicate { $0.ownerUID == ownerUID && $0.date == day })
        )) ?? []
        for old in existing { context.delete(old) }
        context.insert(entry)
        do {
            try context.save()
        } catch {
            errorMessage = "儲存失敗，請重試。"
            return
        }
        dismiss()
        // 先關閉表單，辨識在背景進行；結果到詳細頁查看
        Task { await model.analyze(entry, in: context) }
    }
}
