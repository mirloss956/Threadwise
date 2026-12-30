import SwiftData
import SwiftUI

struct OutfitDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let entry: OutfitEntry

    @Query private var garments: [Garment]
    @State private var model = OutfitViewModel()
    @State private var isConfirmingDelete = false
    @State private var isDeleted = false
    @State private var isEditingTemp = false
    @State private var pendingPhoto: Data?
    @State private var isAskingLinks = false
    @State private var isLoadingPhoto = false
    @State private var photoError: String?

    init(entry: OutfitEntry) {
        self.entry = entry
        let uid = entry.ownerUID
        _garments = Query(filter: #Predicate<Garment> { $0.ownerUID == uid })
    }

    var body: some View {
        ScrollView {
            // 刪除後不可再讀取 model 屬性
            if !isDeleted { content.padding(24) }
        }
        // 內容底部留出 Tab 列（與安全區）的空間，最後一列不會被蓋住
        .contentMargins(.bottom, 96, for: .scrollContent)
        .contentMargins(.top, 8, for: .scrollContent)
        .editorialBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("刪除", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
        }
        .confirmationDialog("刪除這天的穿搭？", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("刪除穿搭紀錄", role: .destructive) {
                isDeleted = true
                context.delete(entry)
                try? context.save()
                dismiss()
            }
        }
        .sheet(isPresented: $isEditingTemp) { EditTemperatureView(entry: entry) }
        .confirmationDialog("更換照片後，已確認的衣物連結要怎麼處理？", isPresented: $isAskingLinks, titleVisibility: .visible) {
            Button("保留已確認的連結") { applyPendingPhoto(keepLinks: true) }
            Button("清除所有連結", role: .destructive) { applyPendingPhoto(keepLinks: false) }
            Button("取消", role: .cancel) { pendingPhoto = nil }
        } message: {
            Text("新照片會重新比對衣櫃。")
        }
        .onAppear {
            model.startIfNeeded(entry, in: context)
            model.autoFitIfNeeded(entry, in: context)
        }
        .onChange(of: entry.photoData) {
            model.startIfNeeded(entry, in: context)
            model.autoFitIfNeeded(entry, in: context)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 20) {
            EditorialHeader(
                title: entry.date.formatted(.dateTime.month().day().weekday(.wide)),
                kicker: entry.date.formatted(.dateTime.year())
            )
            if entry.photoData != nil {
                // 限制高度，標題、照片與下方資訊不必捲動就能同時看到，也不會被底部 Tab 列蓋住
                PersonFitImage(data: entry.displayPhotoData, personRect: entry.displayPersonRect)
                    .aspectRatio(9 / 16, contentMode: .fit)
                    .frame(maxHeight: 460)
                    .frame(maxWidth: .infinity)
                photoFitNotice
            }

            PhotoSourcePicker(isLoading: $isLoadingPhoto, onImageData: { data in
                photoError = nil
                if model.hasLinks(entry) {
                    pendingPhoto = data
                    isAskingLinks = true
                } else {
                    model.replacePhoto(of: entry, with: data, keepLinks: false, in: context)
                }
            }, onError: { photoError = $0 }) {
                Label("更換照片", systemImage: "photo.badge.arrow.down")
                    .font(AppFonts.caption)
            }
            if isLoadingPhoto { LoadingView(message: "讀取照片中") }
            if let photoError { ErrorText(message: photoError) }

            HStack(spacing: 12) {
                Image(systemName: WeatherSymbol.name(for: entry.weatherCode))
                    .accessibilityHidden(true)
                if let text = entry.temperatureText {
                    Text(text).font(AppFonts.headline)
                    if entry.weatherIsManual { Text("手動輸入").editorialLabel() }
                } else {
                    Text("未記錄氣溫").font(AppFonts.caption).foregroundStyle(AppColors.taupeText)
                }
                Spacer()
                Button("修改氣溫") { isEditingTemp = true }
                    .font(AppFonts.caption)
            }
            if let place = entry.locationText {
                Label(place, systemImage: "mappin.and.ellipse")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
            }
            if let note = entry.note { Text(note).font(AppFonts.body) }

            SectionDivider()
            Text("這套穿搭的衣物").font(AppFonts.title)
            garmentsSection
        }
    }

    /// 自動調整的提示與切換：人物不完整時提醒重拍；有調整版時可切換回原圖
    @ViewBuilder
    private var photoFitNotice: some View {
        let disabled = entry.autoFitDisabled == true
        if entry.isPersonIncomplete && !disabled {
            Label("照片中的人物被切到頭或腳，已改為完整顯示。建議重拍全身照。", systemImage: "exclamationmark.triangle")
                .font(AppFonts.caption)
                .foregroundStyle(AppColors.taupeText)
        }
        if entry.adjustedPhotoData != nil || disabled {
            Button(disabled ? "套用自動調整" : "顯示原圖") {
                model.setAutoFitDisabled(!disabled, for: entry, in: context)
            }
            .font(AppFonts.caption)
        }
    }

    private func applyPendingPhoto(keepLinks: Bool) {
        guard let data = pendingPhoto else { return }
        pendingPhoto = nil
        model.replacePhoto(of: entry, with: data, keepLinks: keepLinks, in: context)
    }

    @ViewBuilder
    private var garmentsSection: some View {
        switch entry.status {
        case _ where entry.photoData == nil:
            // 由穿搭推薦建立、沒有照片：衣物已直接連結，不需要比對
            if let items = entry.outfitItems, !items.isEmpty {
                ForEach(items) { item in
                    OutfitItemRow(item: item, entry: entry, garments: garments, model: model)
                }
            }
        case .analyzing:
            LoadingView(message: "AI 正在辨識衣物並比對衣櫃")
        case .notStarted:
            if entry.photoData != nil {
                LoadingView(message: "AI 正在辨識衣物並比對衣櫃")
            }
        case .failed:
            ErrorText(message: entry.analysisError ?? "衣物辨識失敗，穿搭紀錄已保留。")
            PrimaryButton(title: "重試") {
                Task { await model.analyze(entry, in: context) }
            }
        case .done:
            if let items = entry.outfitItems {
                if items.isEmpty {
                    Text("沒有辨識出衣物。照片請盡量完整、清楚地拍到全身。")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                } else {
                    Text("AI 找到的對應衣物需要你確認後才會連結。")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                    ForEach(items) { item in
                        OutfitItemRow(item: item, entry: entry, garments: garments, model: model)
                    }
                }
            }
            if let analyzed = entry.analyzedWardrobeFingerprint,
               analyzed != OutfitViewModel.wardrobeFingerprint(garments) {
                Text("衣櫃有新增或修改衣物，可以重新比對，結果會涵蓋最新的衣櫃。")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
            }
            Button("重新比對衣櫃") {
                Task { await model.analyze(entry, in: context) }
            }
            .buttonStyle(SecondaryButtonStyle())
        }
    }
}

/// 一件穿搭衣物：已連結、待確認的候選，或衣櫃中沒有對應
private struct OutfitItemRow: View {
    @Environment(\.modelContext) private var context
    let item: OutfitItem
    let entry: OutfitEntry
    let garments: [Garment]
    let model: OutfitViewModel

    private var linked: Garment? {
        guard let id = item.linkedGarmentID else { return nil }
        return garments.first { $0.id == id }
    }

    private var candidates: [Garment] {
        item.candidateIDs.compactMap { id in garments.first { $0.id == id } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(AppFonts.headline)
                Text(verbatim: "\(item.category.localized)・\(item.color)")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
            }
            if let linked {
                HStack(spacing: 12) {
                    NavigationLink {
                        GarmentDetailView(garment: linked)
                    } label: {
                        HStack(spacing: 12) {
                            GarmentImage(data: linked.imageData)
                                .frame(width: 60, height: 80)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("已連結衣櫃衣物").editorialLabel()
                                Text(linked.name).font(AppFonts.body).lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Button("取消連結") { model.unlink(item, in: entry, context: context) }
                    .font(AppFonts.caption)
            } else if !candidates.isEmpty {
                Text("衣櫃中可能是這件，請確認：")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
                ForEach(candidates) { garment in
                    HStack(spacing: 12) {
                        GarmentImage(data: garment.imageData)
                            .frame(width: 60, height: 80)
                        Text(garment.name).font(AppFonts.body).lineLimit(2)
                        Spacer()
                        Button("就是這件") {
                            model.confirm(garment, for: item, in: entry, context: context)
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .fixedSize()
                    }
                }
                Button("都不是") { model.rejectCandidates(for: item, in: entry, context: context) }
                    .font(AppFonts.caption)
            } else {
                Text("衣櫃中沒有對應的衣物")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }
}

private struct EditTemperatureView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let entry: OutfitEntry
    @State private var high: String
    @State private var low: String
    @State private var place: String

    init(entry: OutfitEntry) {
        self.entry = entry
        _high = State(initialValue: entry.tempMax.map { String(Int($0.rounded())) } ?? "")
        _low = State(initialValue: entry.tempMin.map { String(Int($0.rounded())) } ?? "")
        _place = State(initialValue: entry.locationText ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("最高溫 °C", text: $high).keyboardType(.numbersAndPunctuation)
                TextField("最低溫 °C", text: $low).keyboardType(.numbersAndPunctuation)
                TextField("氣溫地點（選填）", text: $place)
            }
            .navigationTitle("修改氣溫")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        entry.tempMax = Double(high.trimmingCharacters(in: .whitespaces))
                        entry.tempMin = Double(low.trimmingCharacters(in: .whitespaces))
                        entry.weatherIsManual = true
                        let trimmed = place.trimmingCharacters(in: .whitespacesAndNewlines)
                        // 沒改動預設地點就維持預設標記，否則視為手動輸入
                        if !(entry.locationIsDefault == true && trimmed == entry.locationText) {
                            entry.locationName = trimmed.isEmpty ? nil : trimmed
                            entry.locationIsDefault = nil
                        }
                        try? context.save()
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
