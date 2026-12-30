import SwiftData
import SwiftUI
import TipKit

struct GarmentDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let garment: Garment

    @State private var model = GarmentDetailViewModel()
    @State private var isEditing = false
    @State private var isAddingRecord = false
    @State private var isConfirmingDelete = false
    @State private var isDeleted = false
    @State private var isShowingLabelPhoto = false

    var body: some View {
        ScrollView {
            // 刪除後不可再讀取 model 屬性
            if !isDeleted {
                content.padding(24)
            }
        }
        .editorialBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("編輯") { isEditing = true }
            Button("刪除", systemImage: "trash", role: .destructive) { isConfirmingDelete = true }
        }
        .sheet(isPresented: $isEditing) { EditGarmentView(garment: garment) }
        .sheet(isPresented: $isAddingRecord) { AddCareRecordView(garment: garment) }
        .fullScreenCover(isPresented: $isShowingLabelPhoto) {
            if let data = garment.careLabelImageData {
                CareLabelPhotoViewer(data: data)
            }
        }
        .confirmationDialog("刪除這件衣物？", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("刪除衣物與所有紀錄", role: .destructive, action: delete)
        }
    }

    /// 去背選項：原圖永遠保留，這裡只切換「顯示用」的衍生圖，不會自動批次重跑
    private var cutoutMenu: some View {
        Menu {
            Button("重新去背（更嚴格）", systemImage: "wand.and.sparkles") {
                garment.cutoutMode = nil
                garment.cutoutStrength = min(2, garment.resolvedCutoutStrength + 1)
                try? context.save()
            }
            .disabled(garment.resolvedCutoutStrength >= 2 && !garment.usesOriginalPhoto)

            if garment.usesOriginalPhoto {
                Button("使用去背圖", systemImage: "scissors") {
                    garment.cutoutMode = nil
                    try? context.save()
                }
            } else {
                Button("使用原圖", systemImage: "photo") {
                    garment.cutoutMode = "original"
                    try? context.save()
                }
            }

            if garment.resolvedCutoutStrength > 0 {
                Button("恢復預設去背", systemImage: "arrow.counterclockwise") {
                    garment.cutoutMode = nil
                    garment.cutoutStrength = nil
                    try? context.save()
                }
            }
        } label: {
            Label("去背選項", systemImage: "scissors")
                .font(AppFonts.caption)
                .foregroundStyle(AppColors.taupeText)
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 20) {
            GarmentCutoutImage(
                data: garment.imageData,
                isEnlarged: true,
                strength: garment.resolvedCutoutStrength,
                useOriginal: garment.usesOriginalPhoto
            )
            .frame(height: 360)
            cutoutMenu
            EditorialHeader(title: garment.name, kicker: garment.category)
            MaterialTag(material: garment.material, confirmed: garment.materialConfirmed)

            VStack(spacing: 10) {
                row("顏色", garment.color ?? "未填")
                row("季節", displaySeason)
                row("洗標", garment.hasCareLabel ? "有" : "無")
                row("最近清洗", garment.latestWashRecord?.date.formatted(date: .abbreviated, time: .omitted) ?? "尚無紀錄")
            }
            if let label = garment.careLabelText {
                CareInfoSection(kicker: "Care Label", title: "洗標內容（優先參考）", text: label)
            }
            if let labelData = garment.careLabelImageData {
                VStack(alignment: .leading, spacing: 8) {
                    SectionDivider()
                    Text("洗標照片").font(AppFonts.headline)
                    Button { isShowingLabelPhoto = true } label: {
                        GarmentImage(data: labelData)
                            .frame(height: 160)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("洗標照片，點兩下放大")
                    Text("點一下放大").font(AppFonts.caption).foregroundStyle(AppColors.taupeText)
                }
            }
            if let notes = garment.notes {
                CareInfoSection(kicker: "Notes", title: "備註", text: notes)
            }

            SectionDivider()
            Text("照護指南").font(AppFonts.title)
            if let guide = garment.latestGuide {
                if guide.materialUsed != (garment.material ?? MaterialType.unknown.rawValue) {
                    ErrorText(message: "材質已變更，這份指南是依舊材質產生的，請重新產生。")
                }
                CareGuideContent(guide: guide.asResult)
            } else {
                Text("尚未產生指南。").font(AppFonts.caption)
            }
            if let message = model.errorMessage { ErrorText(message: message) }
            if model.isGenerating { LoadingView(message: "正在整理照護指南") }
            if garment.latestGuide == nil { TipView(GarmentGuideTip()) }
            Button(LocalizedStringKey(garment.latestGuide == nil ? "產生照護指南" : "重新產生指南")) {
                Task { await model.generateGuide(for: garment, context: context) }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(model.isGenerating)

            SectionDivider()
            Text("穿過的 OOTD").font(AppFonts.title)
            if garment.sortedOutfits.isEmpty {
                Text("還沒有連結的 OOTD。").font(AppFonts.caption)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(garment.sortedOutfits) { outfit in
                            NavigationLink {
                                OutfitDetailView(entry: outfit)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    PersonFitImage(data: outfit.displayPhotoData, personRect: outfit.displayPersonRect)
                                        .frame(width: 96, height: 128)
                                    Text(outfit.date.formatted(.dateTime.month().day()))
                                        .font(AppFonts.caption)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            SectionDivider()
            Text("照護紀錄").font(AppFonts.title)
            if garment.records.isEmpty {
                Text("尚無紀錄。").font(AppFonts.caption)
            } else {
                ForEach(garment.sortedRecords) { CareRecordRow(record: $0, showsName: false) }
            }
            PrimaryButton(title: "新增照護紀錄") { isAddingRecord = true }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title.localized).foregroundStyle(AppColors.taupeText)
            Spacer()
            Text(value.localized)
        }
        .font(AppFonts.body)
    }

    private var displaySeason: String {
        guard let season = garment.season,
              season != "未指定",
              season != "四季" else {
            return Constants.seasons[0]
        }
        return season
    }

    private func delete() {
        isDeleted = true
        context.delete(garment)
        do {
            try context.save()
            dismiss()
        } catch {
            context.rollback()
            isDeleted = false
            model.errorMessage = String(localized: "刪除失敗，請重試。")
        }
    }
}

struct AddCareRecordView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let garment: Garment

    @State private var date = Date.now
    @State private var washingMethod: String?
    @State private var dryingMethod: String?
    @State private var selectedOtherMethods: Set<String> = []
    @State private var note = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("日期", selection: $date, in: ...Date.now, displayedComponents: .date)
                }

                Section("洗滌方式（選填）") {
                    Picker("洗滌", selection: $washingMethod) {
                        Text("未選擇").tag(String?.none)
                        ForEach(Constants.washingMethods, id: \.self) { method in
                            Text(method.localized).tag(String?.some(method))
                        }
                    }
                }

                Section("乾燥方式（選填）") {
                    Picker("晾乾／烘乾", selection: $dryingMethod) {
                        Text("未選擇").tag(String?.none)
                        ForEach(Constants.dryingMethods, id: \.self) { method in
                            Text(method.localized).tag(String?.some(method))
                        }
                    }
                }

                Section("其他保養（可複選）") {
                    ForEach(Constants.otherCareMethods, id: \.self) { method in
                        Button {
                            toggleOtherMethod(method)
                        } label: {
                            HStack {
                                Text(method.localized)
                                    .foregroundStyle(AppColors.charcoal)
                                Spacer()
                                if selectedOtherMethods.contains(method) {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(AppColors.charcoal)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Section("備註") {
                    TextField("備註", text: $note, axis: .vertical)
                }

                if let errorMessage {
                    Section { ErrorText(message: errorMessage) }
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppColors.ivory)
            .navigationTitle("新增紀錄")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存", action: save)
                }
            }
            .onChange(of: washingMethod) { errorMessage = nil }
            .onChange(of: dryingMethod) { errorMessage = nil }
        }
    }

    private func toggleOtherMethod(_ method: String) {
        if selectedOtherMethods.contains(method) {
            selectedOtherMethods.remove(method)
        } else {
            selectedOtherMethods.insert(method)
        }
        errorMessage = nil
    }

    private func save() {
        let orderedOthers = Constants.otherCareMethods.filter { selectedOtherMethods.contains($0) }
        guard washingMethod != nil || dryingMethod != nil || !orderedOthers.isEmpty else {
            errorMessage = String(localized: "請至少選擇一項洗滌、乾燥或其他保養方式。")
            return
        }

        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = CareRecord(
            date: date,
            washingMethod: washingMethod,
            dryingMethod: dryingMethod,
            otherMethods: orderedOthers,
            note: trimmedNote.isEmpty ? nil : trimmedNote
        )
        context.insert(record)
        record.garment = garment
        do {
            try context.save()
            dismiss()
        } catch {
            context.rollback()
            errorMessage = String(localized: "儲存失敗，請重試。")
        }
    }
}

/// 洗標照片全螢幕檢視：可雙指縮放，點「關閉」返回
private struct CareLabelPhotoViewer: View {
    @Environment(\.dismiss) private var dismiss
    let data: Data
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { scale = max(1, min(baseScale * $0.magnification, 5)) }
                            .onEnded { _ in baseScale = scale }
                    )
                    .onTapGesture(count: 2) {
                        scale = 1
                        baseScale = 1
                    }
                    .accessibilityLabel("洗標照片")
            }
            Button("關閉") { dismiss() }
                .padding(12)
                .background(.ultraThinMaterial, in: Capsule())
                .padding()
        }
    }
}
