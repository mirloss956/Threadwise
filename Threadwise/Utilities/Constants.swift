import Foundation

enum Constants {
    /// Firebase AI Logic 支援的模型名稱。若日後停用，只需改這一行
    static let geminiModel = "gemini-3.5-flash-lite"
    static let aiTimeout: TimeInterval = 90
    static let maxImageDimension: CGFloat = 1600
    static let maxAITextLength = 600
    /// OOTD 比對衣櫃時，衣櫃縮圖的長邊（px）與 JPEG 品質；縮圖只用來視覺比對，不需要高解析度
    static let wardrobeThumbnailDimension: CGFloat = 320
    static let wardrobeThumbnailQuality: CGFloat = 0.6
    /// OOTD 比對衣櫃時，單次請求最多帶幾件衣櫃衣物（每張縮圖約 10–25KB，一批約 1MB 以內）
    static let wardrobeMatchBatchSize = 40
    /// 分批比對時，同時進行的請求數上限
    static let wardrobeMatchConcurrency = 3
    /// 低於此信心分數（0–100）的比對結果不採用
    static let wardrobeMatchMinConfidence = 50
    /// 新增衣物時的重複提醒：AI 視覺確認的信心分數低於此值就不提醒
    static let duplicateMinConfidence = 70

    static let categories = ["上衣", "褲子", "外套", "裙子", "洋裝", "其他"]
    static let seasons = ["其他", "春", "夏", "秋", "冬"]
    static let washingMethods = ["機洗（一般）", "機洗（柔洗）", "手洗", "乾洗", "局部清潔"]
    static let dryingMethods = ["懸掛陰乾", "平放晾乾", "日曬", "低溫烘乾", "一般烘乾", "通風晾曬"]
    static let otherCareMethods = ["熨燙／蒸氣整燙", "去漬", "使用柔軟精／漂白", "除毛球", "其他"]
    /// 舊版未分類紀錄中屬於洗滌的項目，用於向下相容判斷最近清洗日期
    static let legacyWashingMethods: Set<String> = ["手洗", "機洗", "乾洗", "局部清潔"]
}

enum MaterialType: String, CaseIterable, Identifiable {
    case cotton = "Cotton"
    case polyester = "Polyester"
    case wool = "Wool"
    case linen = "Linen"
    case silk = "Silk"
    case nylon = "Nylon"
    case blend = "Blend"
    case unknown = "Unknown"
    case other = "Other"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cotton: String(localized: "棉 Cotton")
        case .polyester: String(localized: "聚酯纖維 Polyester")
        case .wool: String(localized: "羊毛 Wool")
        case .linen: String(localized: "亞麻 Linen")
        case .silk: String(localized: "絲 Silk")
        case .nylon: String(localized: "尼龍 Nylon")
        case .blend: String(localized: "混紡／成分不明 Blend")
        case .unknown: String(localized: "無法判斷 Unknown")
        case .other: String(localized: "其他 Other")
        }
    }

    /// 清單以外的名稱歸到 Other，原始文字由呼叫端保留
    static func classify(_ raw: String?) -> MaterialType {
        guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return .unknown
        }
        return allCases.first { $0.rawValue.caseInsensitiveCompare(text) == .orderedSame } ?? .other
    }

    static func displayName(for raw: String?) -> String {
        let type = classify(raw)
        return type == .other ? (raw ?? type.displayName) : type.displayName
    }
}
