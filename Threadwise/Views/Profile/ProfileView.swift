import SwiftUI

struct ProfileView: View {
    let uid: String
    let email: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    EditorialHeader(title: "個人", kicker: "Profile", subtitle: email ?? "未提供 Email")
                    SectionDivider()
                    NavigationLink {
                        CareHistoryView(uid: uid)
                    } label: {
                        menuRow("照護紀錄")
                    }
                    SectionDivider()
                    NavigationLink {
                        TravelPackingHomeView(uid: uid)
                    } label: {
                        menuRow("旅行打包清單")
                    }
                    SectionDivider()
                    NavigationLink {
                        AboutView()
                    } label: {
                        menuRow("關於與使用限制")
                    }
                    SectionDivider()
                    if let errorMessage { ErrorText(message: errorMessage) }
                    Button("登出") {
                        do {
                            try AuthService.shared.signOut()
                        } catch {
                            errorMessage = String(localized: "登出失敗，請重試。")
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                }
                .padding(24)
            }
            .editorialBackground()
        }
    }

    private func menuRow(_ title: String) -> some View {
        HStack {
            Text(title.localized).font(AppFonts.headline)
            Spacer()
            Image(systemName: "arrow.right")
        }
        .contentShape(Rectangle())
    }
}

private struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                EditorialHeader(title: "Threadwise", kicker: "Care for what you wear")
                CareInfoSection(kicker: "AI", title: "使用限制", text: "照片無法確認真實纖維成分。材質辨識僅為推測，有洗標時請以洗標為準。")
                CareInfoSection(kicker: "Privacy", title: "資料處理", text: "只有你主動選擇的照片會傳送給 Google Gemini 分析。衣櫃資料保存在本機，目前沒有雲端同步。")
            }
            .padding(24)
        }
        .editorialBackground()
    }
}
