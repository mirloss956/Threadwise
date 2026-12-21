import SwiftUI

struct CareInfoSection: View {
    let kicker: String
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionDivider()
            Text(kicker.localized).editorialLabel().padding(.top, 6)
            Text(title.localized).font(AppFonts.headline)
            Text(text.localized).font(AppFonts.body)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CareGuideContent: View {
    let guide: CareGuideResult

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            CareInfoSection(kicker: "Washing", title: "洗滌", text: guide.washing)
            CareInfoSection(kicker: "Bleaching", title: "漂白", text: guide.bleaching)
            CareInfoSection(kicker: "Drying", title: "晾乾／烘乾", text: guide.drying)
            CareInfoSection(kicker: "Ironing", title: "熨燙", text: guide.ironing)
            CareInfoSection(
                kicker: "Warnings",
                title: "警告與不確定性",
                text: (guide.warnings + [guide.overallCaution])
                    .filter { !$0.isEmpty }
                    .map { "・\($0)" }
                    .joined(separator: "\n")
            )
            CareInfoSection(kicker: "Source", title: "建議依據", text: guide.basis)
            Text("AI 建議僅供參考。若衣物有原始洗標，請以洗標為準。")
                .font(AppFonts.caption)
                .foregroundStyle(AppColors.taupeText)
        }
    }
}
