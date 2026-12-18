import Foundation
import Observation

enum WardrobeFilterMode: String, CaseIterable, Identifiable {
    case category = "依類型"
    case season = "依季節"

    var id: String { rawValue }
}

@MainActor
@Observable
final class WardrobeViewModel {
    var filterMode: WardrobeFilterMode = .category
    var category: String?
    var season: String?
    var selectedGarmentID: UUID?

    static let seasonFilterOptions = ["春", "夏", "秋", "冬", "其他"]

    func filter(_ garments: [Garment]) -> [Garment] {
        garments.filter { garment in
            switch filterMode {
            case .category:
                guard let category else { return true }
                if category == "裙子" {
                    return garment.category == "裙子" || garment.category == "裙裝"
                }
                return garment.category == category
            case .season:
                guard let season else { return true }
                if season == Constants.seasons[0] {
                    return garment.season == nil
                        || garment.season == Constants.seasons[0]
                        || garment.season == "未指定"
                        || garment.season == "四季"
                }
                return garment.season == season
            }
        }
    }
}
