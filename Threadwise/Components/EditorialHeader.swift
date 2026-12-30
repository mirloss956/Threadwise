import SwiftUI

struct EditorialHeader: View {
    let title: String
    let kicker: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(kicker.localized).editorialLabel()
            Text(title.localized)
                .font(AppFonts.display)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle {
                Text(subtitle.localized)
                    .font(AppFonts.caption)
                    .foregroundStyle(AppColors.taupeText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SectionDivider: View {
    var body: some View {
        Rectangle().fill(AppColors.stone).frame(height: 1)
    }
}

struct ErrorText: View {
    let message: String

    var body: some View {
        Label(message.localized, systemImage: "exclamationmark.triangle")
            .font(AppFonts.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LoadingView: View {
    let message: String

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(message.localized).font(AppFonts.caption)
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}

/// 照片；沒有照片時顯示布料色塊
struct GarmentImage: View {
    let data: Data?

    var body: some View {
        if let data, let image = UIImage(data: data) {
            Color.clear
                .overlay(Image(uiImage: image).resizable().scaledToFill())
                .clipped()
                .accessibilityLabel("衣物照片")
        } else {
            WeaveArtwork()
        }
    }
}

/// 依人物框決定如何放進顯示框的照片：
/// 填滿裁切時讓人物完整落在可見範圍內；顯示框放不下整個人物時，改為完整顯示並以模糊背景填充。
/// 沒有人物框（舊資料、沒偵測到人物）時與 GarmentImage 相同。
struct PersonFitImage: View {
    let data: Data?
    let personRect: CGRect?

    var body: some View {
        if let data, let image = UIImage(data: data) {
            GeometryReader { proxy in
                content(image: image, size: proxy.size)
            }
            .clipped()
            .accessibilityLabel("衣物照片")
        } else {
            WeaveArtwork()
        }
    }

    @ViewBuilder
    private func content(image: UIImage, size: CGSize) -> some View {
        let source = image.size
        let fill = max(size.width / source.width, size.height / source.height)
        let scaled = CGSize(width: source.width * fill, height: source.height * fill)
        let person = personRect.map {
            CGRect(x: $0.minX * scaled.width, y: $0.minY * scaled.height,
                   width: $0.width * scaled.width, height: $0.height * scaled.height)
        }
        // 沒有人物框時，若填滿裁切會損失超過 8% 的畫面，就改為完整顯示，避免切到頭腳
        let lossy = max(scaled.width / size.width, scaled.height / size.height) > 1.08
        let overflows = person.map { $0.width > size.width + 1 || $0.height > size.height + 1 } ?? lossy
        if overflows {
            ZStack {
                Image(uiImage: image).resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .blur(radius: 24).clipped()
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(width: size.width, height: size.height)
            }
        } else {
            let focus = person.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: scaled.width / 2, y: scaled.height / 2)
            let x = min(max(0, focus.x - size.width / 2), max(0, scaled.width - size.width))
            let y = min(max(0, focus.y - size.height / 2), max(0, scaled.height - size.height))
            Image(uiImage: image).resizable()
                .frame(width: scaled.width, height: scaled.height)
                .offset(x: -x, y: -y)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }
}

/// 以程式繪製的織紋主視覺
struct WeaveArtwork: View {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 9
            for row in 0...Int(size.height / step) {
                for column in 0...Int(size.width / step) {
                    let horizontal = (row + column) % 2 == 0
                    let rect = CGRect(
                        x: CGFloat(column) * step + (horizontal ? 0 : 2),
                        y: CGFloat(row) * step + (horizontal ? 2 : 0),
                        width: horizontal ? step : 5,
                        height: horizontal ? 5 : step
                    )
                    context.fill(Path(rect), with: .color(AppColors.taupe.opacity(horizontal ? 0.45 : 0.25)))
                }
            }
        }
        .background(AppColors.stone)
        .accessibilityHidden(true)
    }
}
