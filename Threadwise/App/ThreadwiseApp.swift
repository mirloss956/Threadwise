import SwiftData
import SwiftUI

@main
struct ThreadwiseApp: App {
    @State private var appState: AppState

    init() {
        // Firebase 必須在任何 Auth / AI 呼叫之前完成設定
        AppContainer.configureFirebase()
        _appState = State(initialValue: AppState())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .tint(AppColors.charcoal)
                .preferredColorScheme(.light)
        }
        .modelContainer(for: [Garment.self, FabricAnalysis.self, CareGuide.self, CareRecord.self, OutfitEntry.self])
    }
}

private struct RootView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if !AppContainer.isFirebaseConfigured {
            EmptyStateView(
                title: "尚未設定 Firebase",
                message: "請將 GoogleService-Info.plist 放入 StylaDay 資料夾後重新執行。步驟請見 README。"
            )
            .editorialBackground()
        } else {
            switch appState.authState {
            case .checking:
                LoadingView(message: "正在確認登入狀態")
                    .editorialBackground()
            case .signedOut:
                NavigationStack { LoginView() }
            case let .signedIn(uid, email):
                // 切換帳號時重建整個畫面，避免前一位使用者的暫存狀態殘留
                MainTabView(uid: uid, email: email).id(uid)
            }
        }
    }
}

enum AppTab: Hashable { case home, scan, ootd, wardrobe, profile }

struct MainTabView: View {
    let uid: String
    let email: String?
    @State private var tab: AppTab = .home

    var body: some View {
        TabView(selection: $tab) {
            HomeView(uid: uid, tab: $tab)
                .tabItem { Label("Home", systemImage: "house") }
                .tag(AppTab.home)
            ScanView(uid: uid, onSaved: { tab = .wardrobe })
                .tabItem { Label("Scan", systemImage: "viewfinder") }
                .tag(AppTab.scan)
            OutfitCalendarView(uid: uid)
                .tabItem { Label("OOTD", systemImage: "calendar") }
                .tag(AppTab.ootd)
            WardrobeView(uid: uid)
                .tabItem { Label("Wardrobe", systemImage: "square.grid.2x2") }
                .tag(AppTab.wardrobe)
            ProfileView(uid: uid, email: email)
                .tabItem { Label("Profile", systemImage: "person") }
                .tag(AppTab.profile)
        }
    }
}
