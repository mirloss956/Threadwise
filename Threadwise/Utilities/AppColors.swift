import SwiftUI

enum AppColors {
    static let ivory = Color(hex: 0xF5F2EC)
    static let stone = Color(hex: 0xD8D0C5)
    static let taupe = Color(hex: 0x9A9185)
    static let charcoal = Color(hex: 0x292724)
    static let white = Color(hex: 0xFFFFFF)
    /// 次要文字用。Taupe 在 Ivory 上對比不足，小字改用較深的同色系
    static let taupeText = Color(hex: 0x6B6359)
    /// 破壞性操作（如刪除）用的低飽和磚紅色，呼應整體 editorial 色調
    static let rust = Color(hex: 0xA6523D)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

extension View {
    func editorialBackground() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppColors.ivory.ignoresSafeArea())
            .foregroundStyle(AppColors.charcoal)
    }
}
