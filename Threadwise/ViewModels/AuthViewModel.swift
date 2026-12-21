import Foundation
import Observation

@MainActor
@Observable
final class AuthViewModel {
    var email = ""
    var password = ""
    var confirmPassword = ""
    var errorMessage: String?
    var isLoading = false

    private var trimmedEmail: String { email.trimmingCharacters(in: .whitespaces) }

    func signIn() async {
        guard !trimmedEmail.isEmpty, !password.isEmpty else {
            errorMessage = String(localized: "請輸入 Email 與密碼。")
            return
        }
        await run { try await AuthService.shared.signIn(email: self.trimmedEmail, password: self.password) }
    }

    func register() async {
        guard !trimmedEmail.isEmpty, !password.isEmpty else {
            errorMessage = String(localized: "請輸入 Email 與密碼。")
            return
        }
        guard password == confirmPassword else {
            errorMessage = String(localized: "兩次輸入的密碼不一致。")
            return
        }
        await run { try await AuthService.shared.register(email: self.trimmedEmail, password: self.password) }
    }

    private func run(_ action: () async throws -> Void) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            try await action()
        } catch {
            errorMessage = AuthService.message(for: error)
        }
    }
}
