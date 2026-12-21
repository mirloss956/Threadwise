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
