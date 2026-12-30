import SwiftData
import SwiftUI
import TipKit

@main
struct ThreadwiseApp: App {
    @State private var appState: AppState

    init() {
        // Firebase 必須在任何 Auth / AI 呼叫之前完成設定
        AppContainer.configureFirebase()
        _appState = State(initialValue: AppState())
        // TipKit 的提示狀態存在本機，與登入帳號無關
        try? Tips.configure([.displayFrequency(.immediate)])
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .tint(AppColors.charcoal)
                .preferredColorScheme(.light)
        }
        .modelContainer(for: [Garment.self, FabricAnalysis.self, CareGuide.self, CareRecord.self, OutfitEntry.self, TravelPackingList.self])
    }
}

private struct RootView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if !AppContainer.isFirebaseConfigured {
            EmptyStateView(
                title: "尚未設定 Firebase",
                message: "請將 GoogleService-Info.plist 放入 Threadwise 資料夾後重新執行。步驟請見 README。"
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

enum AppTab: Hashable { case ootd, scan, wardrobe, profile }

struct MainTabView: View {
    let uid: String
    let email: String?
    @State private var tab: AppTab = .ootd

    var body: some View {
        TabView(selection: $tab) {
            OutfitCalendarView(uid: uid)
                .tabItem { Label("今日穿搭", systemImage: "calendar") }
                .tag(AppTab.ootd)
            ScanView(uid: uid, onSaved: { tab = .wardrobe })
                .tabItem { Label("Scan", systemImage: "viewfinder") }
                .tag(AppTab.scan)
            WardrobeView(uid: uid)
                .tabItem { Label("Wardrobe", systemImage: "square.grid.2x2") }
                .tag(AppTab.wardrobe)
            ProfileView(uid: uid, email: email)
                .tabItem { Label("Profile", systemImage: "person") }
                .tag(AppTab.profile)
        }
    }
}
