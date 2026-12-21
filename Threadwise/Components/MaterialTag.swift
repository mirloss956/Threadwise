import SwiftUI

struct MaterialTag: View {
    let material: String?
    let confirmed: Bool

    var body: some View {
        Text("\(MaterialType.displayName(for: material))・\(confirmed ? String(localized: "已確認") : String(localized: "未確認"))")
            .font(AppFonts.label)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .overlay(Rectangle().stroke(AppColors.taupe, lineWidth: 1))
    }
}

struct MaterialPicker: View {
    @Binding var selection: MaterialType
    @Binding var custom: String

    var body: some View {
        Picker("材質", selection: $selection) {
            ForEach(MaterialType.allCases) { Text($0.displayName).tag($0) }
        }
        if selection == .other {
            TextField("輸入材質名稱", text: $custom)
        }
    }
}
