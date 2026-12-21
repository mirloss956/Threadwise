import SwiftUI

struct EmptyStateView: View {
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Text(title.localized).font(AppFonts.title)
            Text(message.localized)
                .font(AppFonts.caption)
                .foregroundStyle(AppColors.taupeText)
            if let actionTitle, let action {
                Button(actionTitle.localized, action: action)
                    .buttonStyle(SecondaryButtonStyle())
                    .padding(.top, 8)
            }
        }
        .multilineTextAlignment(.center)
        .padding(32)
    }
}
