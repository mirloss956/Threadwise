import Foundation
import Observation

enum AuthState: Equatable {
    case checking
    case signedOut
    case signedIn(uid: String, email: String?)
}

@MainActor
@Observable
final class AppState {
    private(set) var authState: AuthState = .checking
    @ObservationIgnored private var cancelListener: (() -> Void)?

    init() {
        guard AppContainer.isFirebaseConfigured else { return }
        cancelListener = AuthService.shared.observe { [weak self] state in
            Task { @MainActor in self?.authState = state }
        }
    }
}
