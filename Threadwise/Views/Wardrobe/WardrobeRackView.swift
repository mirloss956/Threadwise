import SwiftUI

struct WardrobeRackView: View {
    let garments: [Garment]
    @Binding var selectedGarmentID: UUID?
    var isSelecting = false
    @Binding var checkedIDs: Set<UUID>

    /// 將衣物平均分配到最多三列；每列都可獨立向右滑動。
    private var rows: [[Garment]] {
        let rowCount = garments.isEmpty ? 1 : min(3, max(1, (garments.count + 3) / 4))
        var buckets = Array(repeating: [Garment](), count: rowCount)
        for (index, garment) in garments.enumerated() {
            buckets[index % rowCount].append(garment)
        }
        return buckets.filter { !$0.isEmpty }
    }

    private var selectedGarment: Garment? {
        guard let selectedGarmentID else { return nil }
        return garments.first { $0.id == selectedGarmentID }
    }

    /// 詳情面板覆蓋的垂直位置：永遠以「第一列」的實際高度為準，
    /// 這樣不管選到的衣物在第幾列，面板都像只有一列衣物時一樣緊接在下方，並蓋住後面幾列。
    @State private var firstRowHeight: CGFloat = 230

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ZStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 28) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, rowGarments in
                        RackRow(garments: rowGarments, selectedGarmentID: $selectedGarmentID, isSelecting: isSelecting, checkedIDs: $checkedIDs)
                            .background(alignment: .top) {
                                if index == 0 {
                                    GeometryReader { proxy in
                                        Color.clear
                                            .preference(key: FirstRowHeightPreferenceKey.self, value: proxy.size.height)
                                    }
                                }
                            }
                    }
                }

                if let selected = selectedGarment {
                    SelectedGarmentSpotlight(garment: selected) {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            selectedGarmentID = nil
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, firstRowHeight + 48)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onPreferenceChange(FirstRowHeightPreferenceKey.self) { firstRowHeight = $0 }

            if selectedGarment == nil {
                Text(isSelecting ? "點選衣物即可勾選" : "點選衣物即可放大檢視")
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
    }
}

private struct FirstRowHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 230
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct RackRow: View {
    let garments: [Garment]
    @Binding var selectedGarmentID: UUID?
    let isSelecting: Bool
    @Binding var checkedIDs: Set<UUID>

    private var hasSelectionInRow: Bool {
        guard let selectedGarmentID else { return false }
        return garments.contains { $0.id == selectedGarmentID }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                        ForEach(garments) { garment in
                            let isSelected = selectedGarmentID == garment.id
                            let hasSelection = selectedGarmentID != nil

                        GarmentItem(
                                garment: garment,
                                isSelected: isSelected,
                                isDimmed: hasSelection && !isSelected,
                                isSelecting: isSelecting,
                                isChecked: checkedIDs.contains(garment.id)
                            ) {
                                if isSelecting {
                                    if !checkedIDs.insert(garment.id).inserted { checkedIDs.remove(garment.id) }
                                    return
                                }
                                withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                                    selectedGarmentID = isSelected ? nil : garment.id
                                }
                            }
                            .id(garment.id)
                            .zIndex(isSelected ? 10 : 0)
                        }
                }
                .padding(.vertical, 8)
                .contentMargins(.horizontal, 24, for: .scrollContent)
            }
            .frame(minHeight: hasSelectionInRow ? 320 : 230, alignment: .top)
            .onChange(of: selectedGarmentID) { _, newID in
                guard let newID, garments.contains(where: { $0.id == newID }) else { return }
                withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
    }
}

private struct GarmentItem: View {
    let garment: Garment
    let isSelected: Bool
    let isDimmed: Bool
    var isSelecting = false
    var isChecked = false
    let onTap: () -> Void

    private var itemWidth: CGFloat { isSelected ? 224 : 132 }
    private var garmentHeight: CGFloat { isSelected ? 270 : 190 }

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 8) {
                GarmentCutoutImage(
                    data: garment.imageData,
                    isEnlarged: isSelected,
                    strength: garment.resolvedCutoutStrength,
                    useOriginal: garment.usesOriginalPhoto
                )
                    .frame(width: itemWidth - 12, height: garmentHeight)

                if !isSelected {
                    VStack(spacing: 3) {
                        Text(garment.name)
                            .font(AppFonts.caption)
                            .foregroundStyle(AppColors.charcoal)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)

                        Text(MaterialType.displayName(for: garment.material))
                            .font(.caption2)
                            .foregroundStyle(AppColors.taupeText)
                            .lineLimit(1)
                    }
                    .frame(width: itemWidth - 8)
                }
            }
            .frame(width: itemWidth)
            .opacity(isDimmed ? 0.52 : 1)
            .scaleEffect(isDimmed ? 0.92 : 1, anchor: .top)
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                if isSelecting {
                    Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(isChecked ? AppColors.charcoal : AppColors.taupeText)
                        .background(Circle().fill(AppColors.white))
                        .padding(4)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChecked ? .isSelected : [])
        .accessibilityLabel("\(garment.name)，\(garment.category)")
        .accessibilityHint(LocalizedStringKey(isSelected ? "已放大，點選可縮小" : "點選可放大檢視"))
    }
}

struct GarmentCutoutImage: View {
    let data: Data?
    let isEnlarged: Bool
    var strength: Int = 0
    var useOriginal: Bool = false

    @State private var cutoutImage: UIImage?
    @State private var originalImage: UIImage?
    @State private var didAttemptCutout = false

    private struct TaskKey: Equatable {
        let data: Data?
        let strength: Int
        let useOriginal: Bool
    }

    var body: some View {
        Group {
            if data != nil {
                if !useOriginal, let resolvedCutout {
                    Image(uiImage: resolvedCutout)
                        .resizable()
                        .scaledToFit()
                        .shadow(
                            color: AppColors.charcoal.opacity(isEnlarged ? 0.22 : 0.14),
                            radius: isEnlarged ? 14 : 6,
                            x: 0,
                            y: isEnlarged ? 10 : 5
                        )
                        .transition(.opacity)
                } else if (useOriginal || didAttemptCutout), let originalImage {
                    // 使用者選擇原圖，或去背失敗／結果可疑時降級顯示原圖
                    Image(uiImage: originalImage)
                        .resizable()
                        .scaledToFit()
                        .transition(.opacity)
                } else {
                    cutoutPlaceholder
                }
            } else {
                cutoutPlaceholder
            }
        }
        .task(id: TaskKey(data: data, strength: strength, useOriginal: useOriginal)) {
            guard let data else {
                cutoutImage = nil
                originalImage = nil
                didAttemptCutout = true
                return
            }
            if originalImage == nil {
                originalImage = UIImage(data: data)
            }
            if useOriginal {
                didAttemptCutout = true
                return
            }
            if let cached = ImageService.cachedCutout(for: data, strength: strength) {
                cutoutImage = cached
                didAttemptCutout = true
                return
            }
            didAttemptCutout = false
            cutoutImage = nil
            let result = await ImageService.cutoutImage(for: data, strength: strength)
            withAnimation(.easeInOut(duration: 0.22)) {
                cutoutImage = result
                didAttemptCutout = true
            }
        }
    }

    private var resolvedCutout: UIImage? {
        if let cutoutImage { return cutoutImage }
        if let data { return ImageService.cachedCutout(for: data, strength: strength) }
        return nil
    }

    private var cutoutPlaceholder: some View {
        ZStack {
            Color.clear
            if !didAttemptCutout {
                ProgressView()
                    .tint(AppColors.charcoal)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}

private struct SelectedGarmentSpotlight: View {
    let garment: Garment
    let onCollapse: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(garment.category.localized) · \((garment.season ?? "未指定季節").localized)")
                        .editorialLabel()
                    Text(garment.name)
                        .font(AppFonts.title)
                }
                Spacer()
                Button("縮小", systemImage: "arrow.down.right.and.arrow.up.left") {
                    onCollapse()
                }
                .labelStyle(.iconOnly)
                .font(.subheadline)
                .foregroundStyle(AppColors.taupeText)
                .padding(8)
                .accessibilityLabel("縮小衣物")
            }

            HStack(spacing: 10) {
                MaterialTag(material: garment.material, confirmed: garment.materialConfirmed)
                if let color = garment.color, !color.isEmpty {
                    Text("顏色：\(color)")
                        .font(AppFonts.caption)
                        .foregroundStyle(AppColors.taupeText)
                }
            }

            NavigationLink {
                GarmentDetailView(garment: garment)
            } label: {
                Text("查看詳情與照護指南")
                    .font(AppFonts.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(AppColors.charcoal)
                    .foregroundStyle(AppColors.white)
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .background(AppColors.white)
        .overlay(Rectangle().stroke(AppColors.stone, lineWidth: 1))
    }
}
