import Foundation
import Observation

@MainActor
@Observable
final class WardrobeViewModel {
    var searchText = ""
    var category: String?

    func filter(_ garments: [Garment]) -> [Garment] {
        let keyword = searchText.trimmingCharacters(in: .whitespaces)
        return garments.filter { garment in
            (category == nil || garment.category == category)
                && (keyword.isEmpty
                    || garment.name.localizedCaseInsensitiveContains(keyword)
                    || MaterialType.displayName(for: garment.material).localizedCaseInsensitiveContains(keyword)
                    || (garment.color ?? "").localizedCaseInsensitiveContains(keyword))
        }
    }
}
