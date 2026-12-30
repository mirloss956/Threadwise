import Foundation
import SwiftData

/// 旅行打包清單。衣物只存 id 與當時的名稱／類別快照，之後刪除衣櫃衣物也不會讓清單壞掉。
@Model
final class TravelPackingList {
    var id: UUID
    var ownerUID: String
    var destination: String
    var latitude: Double
    var longitude: Double
    /// 出發日與回程日，皆為當天 00:00
    var startDate: Date
    var endDate: Date
    var purpose: String?
    var createdAt: Date
    /// 每日天氣；isEstimate 為 true 表示超出預報範圍，改用去年同期天氣估計
    var days: [TravelDayWeather]
    var items: [PackingItem]
    /// 衣櫃缺少、建議補充的項目（純文字）
    var supplements: [String]
    /// AI 的打包策略說明
    var summary: String
    /// 天氣資料的補充說明（例如超出預報範圍）
    var weatherNote: String?
    /// 長途旅行的洗衣與特殊照護提示
    var careTips: [String]

    init(
        ownerUID: String,
        destination: String,
        latitude: Double,
        longitude: Double,
        startDate: Date,
        endDate: Date,
        purpose: String?,
        days: [TravelDayWeather],
        items: [PackingItem],
        supplements: [String],
        summary: String,
        weatherNote: String?,
        careTips: [String]
    ) {
        self.id = UUID()
        self.ownerUID = ownerUID
        self.destination = destination
        self.latitude = latitude
        self.longitude = longitude
        self.startDate = Calendar.current.startOfDay(for: startDate)
        self.endDate = Calendar.current.startOfDay(for: endDate)
        self.purpose = purpose
        self.createdAt = .now
        self.days = days
        self.items = items
        self.supplements = supplements
        self.summary = summary
        self.weatherNote = weatherNote
        self.careTips = careTips
    }

    var dayCount: Int {
        (Calendar.current.dateComponents([.day], from: startDate, to: endDate).day ?? 0) + 1
    }

    var packedCount: Int { items.filter(\.packed).count }

    var dateRangeText: String {
        let format = Date.FormatStyle(date: .abbreviated, time: .omitted)
        return "\(startDate.formatted(format)) – \(endDate.formatted(format))"
    }
}

struct TravelDayWeather: Codable, Hashable, Identifiable {
    var date: Date
    var tempMax: Double
    var tempMin: Double
    var code: Int
    var isEstimate: Bool

    var id: Date { date }

    var temperatureText: String { "\(Int(tempMin.rounded()))°–\(Int(tempMax.rounded()))°" }
}

struct PackingItem: Codable, Hashable, Identifiable {
    var id = UUID()
    /// 對應衣櫃中的衣物 id
    var garmentID: UUID
    var name: String
    var category: String
    var packed = false
    /// 需特別照護或可在旅途中清洗的說明（沿用衣物的材質與照護指南）
    var careNote: String?
    /// 是否適合在旅途中就地清洗
    var washableOnTrip = true
}

/// 送給 AI 的旅行資訊
struct PackingTripContext {
    var destination: String
    var purpose: String?
    var dayCount: Int
    var days: [TravelDayWeather]
    var targets: PackingTargets
}

/// 經過驗證的 AI 結果：garmentIDs 一定都在送出的衣櫃清單中
struct PackingRecommendation: Equatable {
    var garmentIDs: [UUID]
    var summary: String
    var missing: [String]
}

/// 依天數與天氣算出的建議件數，用來提示 AI，也用來在程式端修剪與補充
struct PackingTargets: Equatable {
    var dayCount: Int
    var tops: Int
    var bottoms: Int
    var needsOuterwear: Bool
    /// 有雨或雪的天數
    var precipitationDays: Int
}

enum PackingPlanner {
    static let maxItems = 25

    static func targets(dayCount: Int, days: [TravelDayWeather]) -> PackingTargets {
        let tops = dayCount <= 4 ? dayCount : min(8, 4 + (dayCount - 4) / 3)
        let bottoms = max(1, min(4, (dayCount + 2) / 3))
        let needsOuterwear = days.contains { $0.tempMin < 18 || $0.tempMax - $0.tempMin >= 9 }
        let precipitation = days.filter { isPrecipitation($0.code) }.count
        return PackingTargets(
            dayCount: dayCount, tops: max(1, tops), bottoms: bottoms,
            needsOuterwear: needsOuterwear, precipitationDays: precipitation
        )
    }

    static func isPrecipitation(_ code: Int) -> Bool {
        (51...67).contains(code) || (71...77).contains(code) || (80...86).contains(code) || (95...99).contains(code)
    }

    /// AI 可能挑太多，依類別上限修剪，保留原本順序
    static func trim(_ garments: [Garment], targets: PackingTargets) -> [Garment] {
        var tops = 0, bottoms = 0, dresses = 0, outerwear = 0, others = 0
        var result: [Garment] = []
        for garment in garments where result.count < maxItems {
            switch garment.category {
            case "上衣":
                tops += 1
                if tops > targets.tops + 1 { continue }
            case "褲子", "裙子":
                bottoms += 1
                if bottoms > targets.bottoms + 1 { continue }
            case "洋裝":
                dresses += 1
                if dresses > targets.dayCount { continue }
            case "外套":
                outerwear += 1
                if outerwear > 2 { continue }
            default:
                others += 1
                if others > 4 { continue }
            }
            result.append(garment)
        }
        return result
    }

    /// 程式端判斷的「建議補充」：衣櫃缺少的類型、件數不足、外套與雨具
    static func supplements(selected: [Garment], wardrobe: [Garment], targets: PackingTargets) -> [String] {
        func count(_ garments: [Garment], _ categories: Set<String>) -> Int {
            garments.filter { categories.contains($0.category) }.count
        }
        var result: [String] = []
        let topCategories: Set<String> = ["上衣", "洋裝"]
        let bottomCategories: Set<String> = ["褲子", "裙子"]

        let wardrobeTops = count(wardrobe, topCategories)
        let selectedTops = count(selected, topCategories)
        if wardrobeTops == 0 {
            result.append(String(localized: "衣櫃裡沒有上衣，建議補充上衣"))
        } else if selectedTops == wardrobeTops, selectedTops < targets.tops {
            result.append(String(localized: "上衣不足，建議再補充約 \(targets.tops - selectedTops) 件，或安排在地洗衣"))
        }

        let wardrobeBottoms = count(wardrobe, bottomCategories)
        let selectedBottoms = count(selected, bottomCategories)
        let hasDress = selected.contains { $0.category == "洋裝" }
        if wardrobeBottoms == 0, !hasDress {
            result.append(String(localized: "衣櫃裡沒有褲子或裙子，建議補充"))
        } else if selectedBottoms == wardrobeBottoms, selectedBottoms < targets.bottoms, !hasDress {
            result.append(String(localized: "褲子或裙子不足，建議再補充約 \(targets.bottoms - selectedBottoms) 件"))
        }

        if targets.needsOuterwear, count(wardrobe, ["外套"]) == 0 {
            result.append(String(localized: "天氣偏涼或早晚溫差大，建議帶一件外套（衣櫃目前沒有外套）"))
        }
        if targets.precipitationDays > 0 {
            result.append(String(localized: "預計有 \(targets.precipitationDays) 天降雨或降雪，建議攜帶雨傘或輕便雨衣"))
        }
        return result
    }

    /// 沿用材質與照護指南判斷是否適合在旅途中洗；洗標與指南優先於材質推測
    static func careInfo(for garment: Garment) -> (note: String?, washable: Bool) {
        let material = MaterialType.classify(garment.material)
        let text = ((garment.latestGuide?.washing ?? "") + " " + (garment.careLabelText ?? "")).lowercased()
        let negated = ["不可乾洗", "不能乾洗", "不要乾洗", "do not dry", "no dry"].contains { text.contains($0) }
        let dryClean = !negated && ["乾洗", "dry clean", "dry-clean", "dryclean"].contains { text.contains($0) }
        let handWash = ["手洗", "hand wash", "handwash"].contains { text.contains($0) }

        if dryClean {
            return (String(localized: "照護資料建議乾洗，旅途中不易清洗，建議少穿或排在最後穿。"), false)
        }
        if material == .wool {
            return (String(localized: "羊毛材質，旅途中避免機洗與烘乾，建議手洗後平放晾乾，或回家再處理。"), false)
        }
        if material == .silk {
            return (String(localized: "絲質材質較脆弱，旅途中盡量少洗，必要時溫和手洗、不要擰乾。"), false)
        }
        if handWash {
            return (String(localized: "照護資料建議手洗，可在住處用溫和洗劑手洗並晾乾。"), true)
        }
        return (nil, true)
    }

    /// 長途旅行（5 天以上）的洗衣提示
    static func careTips(items: [PackingItem], dayCount: Int) -> [String] {
        guard dayCount >= 5 else { return [] }
        var tips: [String] = []
        let washable = items.filter { $0.washableOnTrip && ["上衣", "褲子", "裙子", "洋裝"].contains($0.category) }
        if !washable.isEmpty {
            let names = washable.prefix(5).map(\.name).joined(separator: "、")
            tips.append(String(localized: "行程 \(dayCount) 天，下列衣物可在旅途中就地清洗：\(names)。晚上洗好、隔天晾乾，可以少帶幾件。"))
        }
        let special = items.filter { !$0.washableOnTrip }
        if !special.isEmpty {
            let names = special.prefix(5).map(\.name).joined(separator: "、")
            tips.append(String(localized: "需特別照護：\(names)。旅途中避免機洗，建議少量攜帶或安排在行程尾段穿。"))
        }
        return tips
    }
}
