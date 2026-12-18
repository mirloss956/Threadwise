import SwiftUI

/// 全部使用文字樣式，支援 Dynamic Type
enum AppFonts {
    static let display = Font.system(.largeTitle, design: .serif)
    static let title = Font.system(.title2, design: .serif)
    static let headline = Font.system(.headline, design: .serif)
    static let body = Font.system(.body)
    static let caption = Font.system(.footnote)
    static let label = Font.system(.caption, weight: .semibold)
}

extension Text {
    /// 雜誌式英文小標：大寫加字距
    func editorialLabel() -> some View {
        font(AppFonts.label)
            .textCase(.uppercase)
            .tracking(2)
            .foregroundStyle(AppColors.taupeText)
    }
}
