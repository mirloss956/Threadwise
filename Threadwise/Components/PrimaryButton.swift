import SwiftUI

struct PrimaryButton: View {
    let title: String
    var isLoading = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isLoading { ProgressView().tint(AppColors.white) }
                Text(title.localized).tracking(1)
            }
            .font(.system(.subheadline, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(AppColors.charcoal)
            .foregroundStyle(AppColors.white)
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.subheadline, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .overlay(Rectangle().stroke(AppColors.charcoal, lineWidth: 1))
            .foregroundStyle(AppColors.charcoal)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
