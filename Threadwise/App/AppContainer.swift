import FirebaseAppCheck
import FirebaseCore
import Foundation

enum AppContainer {
    static var isFirebaseConfigured: Bool {
        Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") != nil
    }

    static func configureFirebase() {
        guard isFirebaseConfigured else { return }
        #if DEBUG
        // 模擬器／開發用：第一次執行時，把 Console 印出的 debug token 登記到 Firebase App Check
        AppCheck.setAppCheckProviderFactory(AppCheckDebugProviderFactory())
        #else
        AppCheck.setAppCheckProviderFactory(DeviceCheckProviderFactory())
        #endif
        FirebaseApp.configure()
    }

    static let aiService: FabricAIService = GeminiService()
}
