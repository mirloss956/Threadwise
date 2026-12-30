import SwiftUI
import TipKit

/// App 內的操作說明。每個提示按 × 關閉後不會再出現；
/// 想重看的話，刪除 App 重新安裝即可。

struct ScanPhotoTip: Tip {
    var title: Text { Text("衣物有洗標就打開開關") }
    var message: Text? { Text("沒有洗標只要衣物照片；有洗標要衣物與洗標照片都拍，洗標會綁定在這件衣物上。") }
    var image: Image? { Image(systemName: "viewfinder") }
}

struct OutfitCalendarTip: Tip {
    var title: Text { Text("點一天，記錄你的穿搭") }
    var message: Text? { Text("選一張全身照就好，AI 會幫你找出衣服，也會記下當天幾度。") }
    var image: Image? { Image(systemName: "calendar") }
}

struct WardrobeRackTip: Tip {
    var title: Text { Text("點一下衣服看大圖") }
    var message: Text? { Text("再點「查看詳情與照護指南」，就知道這件衣服該怎麼洗。") }
    var image: Image? { Image(systemName: "hand.tap") }
}

struct GarmentGuideTip: Tip {
    var title: Text { Text("想知道怎麼洗？") }
    var message: Text? { Text("按下面的按鈕，AI 會依材質和洗標，告訴你怎麼洗、晾、燙。") }
    var image: Image? { Image(systemName: "text.book.closed") }
}
