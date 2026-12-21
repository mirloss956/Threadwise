import SwiftUI
import TipKit

/// App 內的操作說明。每個提示按 × 關閉後不會再出現；
/// 想重看的話，刪除 App 重新安裝即可。

struct ScanPhotoTip: Tip {
    var title: Text { Text("tip.scan.title") }
    var message: Text? { Text("tip.scan.message") }
    var image: Image? { Image(systemName: "viewfinder") }
}

struct OutfitCalendarTip: Tip {
    var title: Text { Text("tip.ootd.title") }
    var message: Text? { Text("tip.ootd.message") }
    var image: Image? { Image(systemName: "calendar") }
}

struct WardrobeRackTip: Tip {
    var title: Text { Text("tip.wardrobe.title") }
    var message: Text? { Text("tip.wardrobe.message") }
    var image: Image? { Image(systemName: "hand.tap") }
}

struct GarmentGuideTip: Tip {
    var title: Text { Text("tip.guide.title") }
    var message: Text? { Text("tip.guide.message") }
    var image: Image? { Image(systemName: "text.book.closed") }
}
