import Foundation

/// 洗標上單一符號或文字所代表的照護項目
struct CareLabelItem: Decodable, Hashable, Identifiable {
    /// washing, bleaching, drying, ironing, dryCleaning, other
    var category: String
    /// 符號的意義，例如「30°C 機洗柔洗」
    var meaning: String

    var id: String { category + meaning }

    static let categories = ["washing", "bleaching", "drying", "ironing", "dryCleaning", "other"]

    var categoryTitle: String {
        switch category {
        case "washing": String(localized: "洗滌")
        case "bleaching": String(localized: "漂白")
        case "drying": String(localized: "晾乾／烘乾")
        case "ironing": String(localized: "熨燙")
        case "dryCleaning": String(localized: "乾洗")
        default: String(localized: "其他")
        }
    }
}

/// Gemini 洗標掃描回應：文字與洗滌符號的結構化結果
struct CareLabelResult: Decodable, Hashable {
    var isLegible: Bool
    /// 洗標上讀到的原始文字（含多國語言說明）
    var rawText: String
    var items: [CareLabelItem]
    /// 洗標上的成分，例如「棉 80%、聚酯纖維 20%」
    var composition: String
    /// 主要材質英文名（Cotton、Polyester 等），無法判斷填 Unknown
    var primaryMaterial: String
    var warnings: [String]

    var hasContent: Bool {
        !rawText.isEmpty || !items.isEmpty || !composition.isEmpty
    }

    /// 轉成可存入衣物「洗標內容」的文字，供照護指南優先參考
    var asLabelText: String {
        var lines: [String] = []
        if !composition.isEmpty {
            lines.append(String(localized: "成分：\(composition)"))
        }
        for category in CareLabelItem.categories {
            let meanings = items.filter { $0.category == category }.map(\.meaning)
            guard let first = items.first(where: { $0.category == category }) else { continue }
            lines.append("\(first.categoryTitle)：\(meanings.joined(separator: "、"))")
        }
        if !rawText.isEmpty {
            lines.append(String(localized: "洗標文字：\(rawText)"))
        }
        return lines.joined(separator: "\n")
    }
}
