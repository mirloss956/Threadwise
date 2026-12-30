import SwiftData
import SwiftUI

/// 依天氣與衣櫃推薦一套穿搭，可一鍵存成 OOTD 或換一套
struct RecommendOutfitView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let uid: String
    @Query private var garments: [Garment]
    @State private var model: OutfitRecommendationViewModel
    @State private var isConfirmingReplace = false

    private static let occasions = ["上班", "休閒", "約會", "運動", "正式場合"]

    init(uid: String, date: Date) {
        self.uid = uid
        _garments = Query(filter: #Predicate<Garment> { $0.ownerUID == uid })
        _model = State(initialValue: OutfitRecommendationViewModel(date: date))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("日期與氣溫") {
                    DatePicker(
                        "日期",
                        selection: $model.date,
                        in: Calendar.current.startOfDay(for: .now)...(Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now),
                        displayedComponents: .date
                    )
                    HStack {
                        TextField("最高溫 °C", text: $model.tempMax).keyboardType(.numbersAndPunctuation)
                        TextField("最低溫 °C", text: $model.tempMin).keyboardType(.numbersAndPunctuation)
                    }
                    TextField("氣溫地點（選填）", text: $model.location)
                    Button {
                        Task { await model.fetchWeather() }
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
                Section("場合") {
                    TextField("場合（選填，例如上班、休閒）", text: $model.occasion)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            ForEach(Self.occasions, id: \.self) { value in
                                Button(value.localized) { model.occasion = value.localized }
                                    .font(AppFonts.caption)
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                Section {
                    Button {
                        Task { await model.recommend(from: garments, avoidingShown: false) }
                    } label: {
                        if model.isRecommending && !model.hasRecommendation {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Label("推薦今天的穿搭", systemImage: "sparkles").frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(model.isRecommending || model.isFetchingWeather)
                    if let message = model.insufficientMessage {
                        Text(message)
                            .font(AppFonts.caption)
                            .foregroundStyle(AppColors.taupeText)
                    }
                    if let message = model.errorMessage { ErrorText(message: message) }
                }
                if model.hasRecommendation { resultSection }
            }
            .scrollContentBackground(.hidden)
            .background(AppColors.ivory)
            .navigationTitle("穿搭推薦")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("關閉") { dismiss() } }
            }
            .task { await model.fetchWeather() }
            .onChange(of: model.date) {
                model.resetRecommendation()
                Task { await model.fetchWeather() }
            }
            .confirmationDialog("這天已有穿搭紀錄", isPresented: $isConfirmingReplace, titleVisibility: .visible) {
                Button("用推薦取代衣物連結") { save() }
            } message: {
                Text("原本的照片會保留，但已連結的衣物會改成這套推薦。")
            }
        }
    }

    private var resultSection: some View {
        Section("推薦搭配") {
            ForEach(model.recommended) { garment in
                HStack(spacing: 12) {
                    GarmentImage(data: garment.imageData)
                        .frame(width: 60, height: 80)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(garment.name).font(AppFonts.body).lineLimit(2)
                        Text(verbatim: "\(garment.category.localized)・\(garment.color ?? "")")
                            .font(AppFonts.caption)
                            .foregroundStyle(AppColors.taupeText)
                    }
                }
            }
            Text(model.reason).font(AppFonts.body)
            Button {
                if model.existingEntry(uid: uid, in: context) == nil { save() } else { isConfirmingReplace = true }
            } label: {
                Label("存成 OOTD", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
            }
            .disabled(model.isRecommending)
            Button {
                Task { await model.recommend(from: garments, avoidingShown: true) }
            } label: {
                if model.isRecommending {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Label("換一套", systemImage: "arrow.triangle.2.circlepath").frame(maxWidth: .infinity)
                }
            }
            .disabled(model.isRecommending)
        }
    }

    private func save() {
        if model.saveAsOutfit(uid: uid, in: context) { dismiss() }
    }
}
