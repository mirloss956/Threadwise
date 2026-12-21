import Foundation

extension String {
    /// 以字串本身當 key 查 String Catalog。
    /// 用在「存進 SwiftData 的固定值」（例如類型、季節、洗滌方式）與元件參數；
    /// 找不到翻譯時原樣回傳，所以使用者自己輸入的文字不會被改動。
    var localized: String {
        String(localized: String.LocalizationValue(self))
    }
}

enum AppLanguage {
    /// 給 Gemini 的回覆語言指示，跟著 App 目前語言走
    static var aiInstruction: String {
        Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true
            ? "Reply in English."
            : "請用繁體中文回答。"
    }
}
