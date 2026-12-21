import FirebaseAuth
import Foundation

struct AuthService {
    static let shared = AuthService()

    /// 監聽登入狀態，Firebase 會自動恢復上次的登入
    func observe(_ onChange: @escaping (AuthState) -> Void) -> () -> Void {
        let handle = Auth.auth().addStateDidChangeListener { _, user in
            if let user {
                onChange(.signedIn(uid: user.uid, email: user.email))
            } else {
                onChange(.signedOut)
            }
        }
        return { Auth.auth().removeStateDidChangeListener(handle) }
    }

    func signIn(email: String, password: String) async throws {
        _ = try await Auth.auth().signIn(withEmail: email, password: password)
    }

    func register(email: String, password: String) async throws {
        _ = try await Auth.auth().createUser(withEmail: email, password: password)
    }

    func signOut() throws {
        try Auth.auth().signOut()
    }

    static func message(for error: Error) -> String {
        switch (error as NSError).code {
        case 17008: String(localized: "Email 格式不正確。")
        case 17004, 17009, 17011: String(localized: "Email 或密碼錯誤。密碼需至少 6 個字元。")
        case 17007: String(localized: "這個 Email 已經註冊過。")
        case 17026: String(localized: "密碼強度不足，請至少使用 6 個字元。")
        case 17020: String(localized: "網路連線失敗，請檢查網路後重試。")
        case 17010: String(localized: "嘗試次數過多，請稍後再試。")
        case 17005: String(localized: "此帳號已停用。")
        case 17006: String(localized: "Firebase 尚未啟用 Email/Password 登入方式。")
        default: String(localized: "操作失敗，請稍後再試。")
        }
    }
}
