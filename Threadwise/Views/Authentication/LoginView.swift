import SwiftUI

struct LoginView: View {
    @State private var model = AuthViewModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                EditorialHeader(title: "Threadwise", kicker: "Care for what you wear", subtitle: "登入你的衣櫃")
                    .padding(.top, 48)
                WeaveArtwork().frame(height: 140)
                AuthField(title: "Email", text: $model.email)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                AuthField(title: "Password", text: $model.password, secure: true)
                    .textContentType(.password)
                if let message = model.errorMessage { ErrorText(message: message) }
                PrimaryButton(title: "登入", isLoading: model.isLoading) {
                    Task { await model.signIn() }
                }
                NavigationLink("還沒有帳號？前往註冊") { RegisterView() }
                    .font(AppFonts.caption)
            }
            .padding(24)
        }
        .editorialBackground()
    }
}

struct AuthField: View {
    let title: String
    @Binding var text: String
    var secure = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.localized).editorialLabel()
            Group {
                if secure {
                    SecureField(title.localized, text: $text)
                } else {
                    TextField(title.localized, text: $text)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            SectionDivider()
        }
    }
}
