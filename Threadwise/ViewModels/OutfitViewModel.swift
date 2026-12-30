import CryptoKit
import Foundation
import Observation
import SwiftData

/// 新增穿搭：存檔、取氣溫、AI 辨識照片中的衣物並比對衣櫃
@MainActor
@Observable
final class OutfitViewModel {
    var isFetchingWeather = false
    var weatherMessage: String?

    /// 正在比對中的穿搭 id。離開頁面後比對仍在背景進行，重新進入時靠它避免重複觸發
    private static var running = Set<UUID>()
    private static var fitting = Set<UUID>()

    private let service: FabricAIService

    init(service: FabricAIService = AppContainer.aiService) {
        self.service = service
    }

    func fetchWeather(for date: Date) async -> DayWeather? {
        isFetchingWeather = true
        weatherMessage = nil
        defer { isFetchingWeather = false }
        do {
            return try await WeatherService.shared.weather(on: date)
        } catch {
            weatherMessage = error.localizedDescription
            return nil
        }
    }

    /// 進入穿搭頁時呼叫：需要時才自動比對。
    /// 已有結果且照片沒換、或上次失敗（等使用者按重試）、或正在比對中，都不會重複呼叫 AI。
    func startIfNeeded(_ entry: OutfitEntry, in context: ModelContext) {
        guard entry.photoData != nil, !Self.running.contains(entry.id) else { return }
        switch entry.status {
        case .notStarted, .analyzing:
            // analyzing 但不在 running 中：上次比對被中斷（例如 app 被關閉），重跑
            break
        case .failed:
            return
        case .done:
            // 舊資料沒有指紋時視為有效，補上目前指紋，不重跑
            if entry.analyzedPhotoFingerprint == nil {
                entry.analyzedPhotoFingerprint = entry.currentPhotoFingerprint
                try? context.save()
                return
            }
            guard entry.analyzedPhotoFingerprint != entry.currentPhotoFingerprint else { return }
        }
        // 不用 .task：離開頁面時不要取消請求，結果仍會寫入
        Task { await analyze(entry, in: context) }
    }

    /// 自動調整照片：背景偵測人物並產生顯示版，不動原圖。
    /// 已處理過同一張照片、使用者取消自動調整、或正在處理中時不會重跑；偵測失敗則維持原圖。
    func autoFitIfNeeded(_ entry: OutfitEntry, in context: ModelContext) {
        guard let photo = entry.photoData, entry.autoFitDisabled != true,
              !Self.fitting.contains(entry.id) else { return }
        let fingerprint = entry.currentPhotoFingerprint
        // 演算法改版（PhotoAutoFit.version）後，舊紀錄的鍵不同，會自動重新偵測
        let fitKey = fingerprint.map { "\($0)|v\(PhotoAutoFit.version)" }
        guard entry.photoFitSourceFingerprint != fitKey || entry.photoFitStatus == nil else { return }
        let entryID = entry.id
        Self.fitting.insert(entryID)
        // 不用 .task：離開頁面時不要取消，結果仍會寫入
        Task {
            let result = await Task.detached(priority: .userInitiated) { PhotoAutoFit.process(photo) }.value
            Self.fitting.remove(entryID)
            guard entry.modelContext != nil, !entry.isDeleted else { return }
            // 處理期間照片被更換：結果屬於舊照片，丟掉並重跑
            guard entry.currentPhotoFingerprint == fingerprint else {
                autoFitIfNeeded(entry, in: context)
                return
            }
            entry.adjustedPhotoData = result.data
            entry.photoFitStatus = result.status.rawValue
            entry.photoPersonRect = result.originalPersonRect.map { [$0.minX, $0.minY, $0.width, $0.height] }
            entry.adjustedPersonRect = result.personRect.map { [$0.minX, $0.minY, $0.width, $0.height] }
            entry.photoFitSourceFingerprint = fitKey
            try? context.save()
        }
    }

    /// 使用者切換：true 顯示原圖（取消自動調整），false 重新啟用
    func setAutoFitDisabled(_ disabled: Bool, for entry: OutfitEntry, in context: ModelContext) {
        entry.autoFitDisabled = disabled
        try? context.save()
        if !disabled { autoFitIfNeeded(entry, in: context) }
    }

    /// 辨識照片中的衣物，並在使用者的衣櫃中找出可能對應的衣物。
    /// 只產生候選，不會自動連結；要使用者確認後才建立連結。
    /// 失敗時保留穿搭紀錄，狀態設為 failed，之後可重新比對。
    func analyze(_ entry: OutfitEntry, in context: ModelContext) async {
        guard let photo = entry.photoData, !Self.running.contains(entry.id) else { return }
        let entryID = entry.id
        Self.running.insert(entryID)
        defer { Self.running.remove(entryID) }
        let fingerprint = entry.currentPhotoFingerprint
        entry.status = .analyzing
        entry.analysisError = nil
        try? context.save()
        let uid = entry.ownerUID
        // 整個衣櫃都參與比對（由服務層分批送出），不再只取最新幾件
        let wardrobe = (try? context.fetch(FetchDescriptor<Garment>(
            predicate: #Predicate { $0.ownerUID == uid },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        ))) ?? []
        let wardrobeFingerprint = Self.wardrobeFingerprint(wardrobe)
        // 縮圖在背景執行緒產生（ImageIO 直接縮圖，並有記憶體快取）
        let sources = wardrobe.map { (key: "\($0.id.uuidString)-\($0.updatedAt.timeIntervalSince1970)", data: $0.imageData) }
        let thumbnails = await Task.detached(priority: .userInitiated) {
            sources.map { source in source.data.flatMap { ImageService.matchingThumbnail(from: $0, key: source.key) } }
        }.value
        do {
            let detected = try await service.matchOutfitGarments(
                imageData: photo,
                wardrobe: wardrobe.enumerated().map { index, garment in
                    WardrobeEntry(
                        name: garment.name,
                        category: garment.category,
                        color: garment.color ?? "未填",
                        material: MaterialType.displayName(for: garment.material),
                        thumbnail: thumbnails[index]
                    )
                }
            )
            // 重新比對時，已確認的連結保留；其餘重新產生候選
            let kept = (entry.outfitItems ?? []).filter { $0.linkedGarmentID != nil }
            let keptIDs = Set(kept.compactMap(\.linkedGarmentID))
            let fresh = detected.map { item in
                OutfitItem(
                    name: item.name,
                    category: item.category,
                    color: item.color,
                    // 程式端再驗證一次：編號必須存在於送出的衣櫃清單，且不重複
                    candidateIDs: Self.uniqueValid(item.matchIndexes ?? [], count: wardrobe.count)
                        .map { wardrobe[$0].id }.filter { !keptIDs.contains($0) }
                )
            }
            // 比對期間紀錄被刪除就不再寫入
            guard entry.modelContext != nil, !entry.isDeleted else { return }
            // 比對期間照片被更換：這份結果屬於舊照片，丟掉並用新照片重跑
            if entry.currentPhotoFingerprint != fingerprint {
                entry.status = .notStarted
                try? context.save()
                Task { await analyze(entry, in: context) }
                return
            }
            entry.outfitItems = kept + fresh
            entry.analyzedPhotoFingerprint = fingerprint
            entry.analyzedWardrobeFingerprint = wardrobeFingerprint
            entry.analyzedAt = .now
            entry.status = .done
        } catch {
            guard entry.modelContext != nil, !entry.isDeleted else { return }
            if entry.currentPhotoFingerprint != fingerprint {
                entry.status = .notStarted
                try? context.save()
                Task { await analyze(entry, in: context) }
                return
            }
            entry.analysisError = Self.message(for: error)
            entry.status = .failed
        }
        try? context.save()
    }

    /// 衣櫃指紋：由衣物 id 與最後修改時間組成。新增、刪除或修改衣物（含換照片）後會改變，用來提示可重新比對
    static func wardrobeFingerprint(_ garments: [Garment]) -> String {
        let text = garments
            .map { "\($0.id.uuidString):\($0.updatedAt.timeIntervalSince1970)" }
            .sorted()
            .joined(separator: "|")
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func uniqueValid(_ indexes: [Int], count: Int) -> [Int] {
        var seen = Set<Int>()
        return indexes.filter { (0..<count).contains($0) && seen.insert($0).inserted }
    }

    private static func message(for error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return String(localized: "目前沒有網路連線，連上網路後請重試。")
            case .timedOut:
                return String(localized: "連線逾時，請稍後重試。")
            default: break
            }
        }
        return String(localized: "衣物辨識失敗，穿搭紀錄已保留。")
    }

    /// 這筆穿搭是否有使用者已確認的衣物連結
    func hasLinks(_ entry: OutfitEntry) -> Bool {
        !(entry.linkedGarments ?? []).isEmpty || (entry.outfitItems ?? []).contains { $0.linkedGarmentID != nil }
    }

    /// 更換穿搭照片：舊的比對結果失效並重新比對。
    /// keepLinks 為 true 時保留使用者已確認的連結（其餘候選重新產生）；false 時清除全部連結與比對結果。
    /// 照片存在 SwiftData 的外部儲存，指定新資料後舊檔會由系統清除，不會殘留。
    func replacePhoto(of entry: OutfitEntry, with data: Data, keepLinks: Bool, in context: ModelContext) {
        // 比對進行中換照片：舊請求結果以指紋判斷已過期，這裡直接重設狀態
        entry.photoData = data
        // 新照片重新自動調整；調整版與使用者的取消選擇都屬於舊照片
        entry.adjustedPhotoData = nil
        entry.photoFitStatus = nil
        entry.photoPersonRect = nil
        entry.adjustedPersonRect = nil
        entry.photoFitSourceFingerprint = nil
        entry.autoFitDisabled = nil
        entry.analyzedPhotoFingerprint = nil
        entry.analyzedAt = nil
        entry.analysisError = nil
        entry.status = .notStarted
        if keepLinks {
            // 未確認的候選屬於舊照片，丟掉；已確認的連結保留
            entry.outfitItems = (entry.outfitItems ?? []).filter { $0.linkedGarmentID != nil }.map {
                var item = $0
                item.candidateIDs = []
                return item
            }
        } else {
            entry.outfitItems = nil
            entry.linkedGarments = []
        }
        try? context.save()
        autoFitIfNeeded(entry, in: context)
        Task { await analyze(entry, in: context) }
    }

    /// 使用者確認：把這件衣物與穿搭雙向連結
    func confirm(_ garment: Garment, for item: OutfitItem, in entry: OutfitEntry, context: ModelContext) {
        guard var items = entry.outfitItems, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].linkedGarmentID = garment.id
        items[index].candidateIDs = []
        entry.outfitItems = items
        if !(entry.linkedGarments ?? []).contains(where: { $0.id == garment.id }) {
            entry.linkedGarments = (entry.linkedGarments ?? []) + [garment]
        }
        try? context.save()
    }

    /// 這些候選都不對：清掉候選，顯示為沒有對應
    func rejectCandidates(for item: OutfitItem, in entry: OutfitEntry, context: ModelContext) {
        guard var items = entry.outfitItems, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].candidateIDs = []
        entry.outfitItems = items
        try? context.save()
    }

    /// 取消連結
    func unlink(_ item: OutfitItem, in entry: OutfitEntry, context: ModelContext) {
        guard var items = entry.outfitItems, let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        if let id = item.linkedGarmentID {
            entry.linkedGarments = (entry.linkedGarments ?? []).filter { $0.id != id }
        }
        items[index].linkedGarmentID = nil
        entry.outfitItems = items
        try? context.save()
    }
}
