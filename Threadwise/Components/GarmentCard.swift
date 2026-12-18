import SwiftUI

struct GarmentCard: View {
    let garment: Garment

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GarmentImage(data: garment.imageData)
                .aspectRatio(3 / 4, contentMode: .fit)
            Text(garment.name)
                .font(AppFonts.headline)
                .lineLimit(2)
            Text(MaterialType.displayName(for: garment.material))
                .font(AppFonts.caption)
                .foregroundStyle(AppColors.taupeText)
                .lineLimit(2)
        }
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .combine)
    }
}
