import SwiftUI

struct RegisterView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model = AuthViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                EditorialHeader(title: "建立帳號", kicker: "Join Threadwise")
                AuthField(title: "Email", text: $model.email)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                AuthField(title: "Password", text: $model.password, secure: true)
                    .textContentType(.newPassword)
                AuthField(title: "確認密碼", text: $model.confirmPassword, secure: true)
                    .textContentType(.newPassword)
                if let message = model.errorMessage { ErrorText(message: message) }
                PrimaryButton(title: "註冊", isLoading: model.isLoading) {
                    Task { await model.register() }
                }
                Button("返回登入") { dismiss() }
                    .font(AppFonts.caption)
            }
            .padding(24)
        }
        .editorialBackground()
    }
}
