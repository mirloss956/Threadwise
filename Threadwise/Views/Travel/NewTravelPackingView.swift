import SwiftData
import SwiftUI

/// 輸入目的地、日期與旅行性質，產生打包清單
struct NewTravelPackingView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    let uid: String
    let onCreated: (TravelPackingList) -> Void
    @Query private var garments: [Garment]
    @State private var model = TravelPackingViewModel()

    private static let purposes = ["出差", "休閒", "戶外", "海灘度假", "滑雪", "正式場合"]

    init(uid: String, onCreated: @escaping (TravelPackingList) -> Void) {
        self.uid = uid
        self.onCreated = onCreated
        _garments = Query(filter: #Predicate<Garment> { $0.ownerUID == uid })
    }

    var body: some View {
        NavigationStack {
            Form {
                destinationSection
                dateSection
                purposeSection
                Section {
                    Button {
                        Task { await generate() }
                    } label: {
                        if model.isGenerating {
                            ProgressView().frame(maxWidth: .infinity)
                        } else {
                            Label("產生打包清單", systemImage: "suitcase").frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(!model.canGenerate)
                    if garments.isEmpty {
                        Text("衣櫃還沒有衣物，請先新增衣物再產生打包清單。")
                            .font(AppFonts.caption)
                            .foregroundStyle(AppColors.taupeText)
                    }
                    if let message = model.errorMessage { ErrorText(message: message) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppColors.ivory)
            .navigationTitle("新增打包清單")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("關閉") { dismiss() } }
            }
            .interactiveDismissDisabled(model.isGenerating)
        }
    }

    private var destinationSection: some View {
        Section("目的地") {
            HStack {
                TextField("搜尋城市或地名", text: $model.query)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit { Task { await model.search() } }
                    .onChange(of: model.query) { model.queryChanged() }
                if model.isSearching {
                    ProgressView()
                } else {
                    Button("搜尋") { Task { await model.search() } }
                        .buttonStyle(.borderless)
                        .disabled(model.query.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if let place = model.selectedPlace {
                Label(place.displayName, systemImage: "mappin.and.ellipse")
                    .font(AppFonts.caption)
            }
            ForEach(model.results) { place in
                Button { model.select(place) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name).font(AppFonts.body)
                        Text(place.displayName).font(AppFonts.caption).foregroundStyle(AppColors.taupeText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let message = model.searchMessage { ErrorText(message: message) }
        }
    }

    private var dateSection: some View {
        Section("日期") {
            DatePicker("出發日期", selection: $model.startDate, in: model.earliestStart...model.latestStart, displayedComponents: .date)
                .onChange(of: model.startDate) { model.startDateChanged() }
            Picker("回程方式", selection: $model.usesDayCount) {
                Text("回程日期").tag(false)
                Text("旅行天數").tag(true)
            }
            .pickerStyle(.segmented)
            if model.usesDayCount {
                Stepper(value: $model.dayCount, in: 1...TravelPackingViewModel.maxTripDays) {
                    Text("共 \(model.dayCount) 天")
                }
            } else {
                DatePicker("回程日期", selection: $model.endDate, in: model.startDate..., displayedComponents: .date)
            }
            if let message = model.dateError { ErrorText(message: message) }
        }
    }

    private var purposeSection: some View {
        Section("旅行性質") {
            TextField("旅行性質（選填，例如出差、休閒、戶外）", text: $model.purpose)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(Self.purposes, id: \.self) { value in
                        Button(value.localized) { model.purpose = value.localized }
                            .font(AppFonts.caption)
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    private func generate() async {
        if let list = await model.generate(uid: uid, wardrobe: garments, in: context) {
            onCreated(list)
            dismiss()
        }
    }
}
