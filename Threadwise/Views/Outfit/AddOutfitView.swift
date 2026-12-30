import PhotosUI
import SwiftData
import SwiftUI

struct AddOutfitView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let uid: String
    @State private var date: Date
    @State private var photoData: Data?
    @State private var note = ""
    @State private var tempMax = ""
    @State private var tempMin = ""
    @State private var autoMax = ""
    @State private var autoMin = ""
    @State private var weatherCode: Int?
    @State private var location = ""
    @State private var autoLocation = ""
    @State private var locationIsDefault = false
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
                    PhotoSourcePicker(isLoading: $isLoadingPhoto, onImageData: { data in
                        photoData = data
                        errorMessage = nil
                    }, onError: { message in
                        errorMessage = message
                    }) {
                        Text(LocalizedStringKey(photoData == nil ? "拍照或從相簿選擇" : "更換照片"))
                    }
                    if isLoadingPhoto { LoadingView(message: "讀取照片中") }
                    Text("儲存後 AI 會辨識照片中的衣服，並比對你的衣櫃。")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                }
                Section("日期與氣溫") {
                    DatePicker("日期", selection: $date, in: ...Date.now, displayedComponents: .date)
                    HStack {
                        TextField("最高溫 °C", text: $tempMax).keyboardType(.numbersAndPunctuation)
                        TextField("最低溫 °C", text: $tempMin).keyboardType(.numbersAndPunctuation)
                    }
                    TextField("氣溫地點（選填）", text: $location)
                    if locationIsDefault && location == autoLocation {
                        Text("無法取得目前位置，暫以台北市（預設）的氣溫為準。")
                            .font(AppFonts.caption)
                            .foregroundStyle(AppColors.taupeText)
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
        }
    }

    /// 使用者手動改過的氣溫，不會被自動結果覆蓋
    private func autoFillWeather() async {
        let locationEdited = location != autoLocation
        guard !(manualEdited && locationEdited), let weather = await model.fetchWeather(for: date) else { return }
        if !manualEdited {
            autoMax = String(Int(weather.tempMax.rounded()))
            autoMin = String(Int(weather.tempMin.rounded()))
            tempMax = autoMax
            tempMin = autoMin
            weatherCode = weather.code
        }
        if !locationEdited {
            autoLocation = weather.isDefaultLocation ? String(localized: "台北市") : (weather.locationName ?? "")
            location = autoLocation
            locationIsDefault = weather.isDefaultLocation
        }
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
        let trimmedLocation = location.trimmingCharacters(in: .whitespacesAndNewlines)
        if locationIsDefault && location == autoLocation {
            entry.locationIsDefault = true
        } else if !trimmedLocation.isEmpty {
            entry.locationName = trimmedLocation
        }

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
            errorMessage = String(localized: "儲存失敗，請重試。")
            return
        }
        dismiss()
        // 先關閉表單，辨識在背景進行；結果到詳細頁查看
        model.autoFitIfNeeded(entry, in: context)
        Task { await model.analyze(entry, in: context) }
    }
}
