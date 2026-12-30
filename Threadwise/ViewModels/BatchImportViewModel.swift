import CryptoKit
import Network
import Observation
import PhotosUI
import SwiftData
import SwiftUI

/// 批次匯入衣物：多張照片各視為一件衣物，由 AI 辨識後列成預覽清單，使用者確認後一次存入衣櫃
@MainActor
@Observable
final class BatchImportViewModel {
    enum Status: Equatable {
        case loading            // 讀取並壓縮照片
        case queued             // 等待 AI（受並行數量限制）
        case analyzing          // AI 辨識中
        case ready              // 辨識完成，可確認
        case failed(String)     // 單張失敗，不影響其他
        case duplicate(DuplicateKind) // 重複照片，預設不匯入
        case labelOnly          // 只有洗標的照片：洗標不能單獨成為衣物，不匯入
    }

    /// inWardrobe／inBatch：相同照片；similar：照片不同，但衣櫃裡好像已有類似的衣服（辨識完成後才判斷）
    enum DuplicateKind: Equatable { case inWardrobe, inBatch, similar }

    struct Item: Identifiable {
        let id = UUID()
        var imageData: Data?
        var thumbnail: UIImage?
        var hash: String?
        var status: Status = .loading
        var name = ""
        var category = Constants.categories[0]
        var color = ""
        var season = Constants.seasons[0]
        var material: MaterialType = .unknown
        var customMaterial = ""
        /// AI 辨識結果永遠不會自動確認，必須由使用者在編輯頁手動勾選
        var materialConfirmed = false
        var hasCareLabel = false
        var careLabelText = ""
        var attempts = 0
        /// 重複照片時，使用者選擇仍要匯入
        var forceImport = false
        /// 辨識完成後，正在檢查衣櫃是否已有類似的衣服；檢查完成前不能存入
        var isCheckingSimilar = false
        /// 衣櫃裡最像的 1–3 件（狀態為 .duplicate(.similar) 時才有）
        var similar: [DuplicateMatch] = []

        var isSavable: Bool {
            if case .ready = status { return !isCheckingSimilar && !name.trimmingCharacters(in: .whitespaces).isEmpty }
            return false
        }
    }

    static let maxPhotos = 20
    static let concurrency = 3
    /// 暫時性錯誤（逾時、服務忙碌、網路）自動重試的次數；超過後交給使用者手動重試
    static let autoRetries = 1

    var items: [Item] = []
    var isOffline = false
    var saveError: String?

    @ObservationIgnored private var pickerItems: [UUID: PhotosPickerItem] = [:]
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var queue: [UUID] = []
    @ObservationIgnored private var running = 0
    @ObservationIgnored private var existingHashes: Set<String>?
    @ObservationIgnored private var wardrobe: [Garment] = []
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private let service: FabricAIService

    init(service: FabricAIService = AppContainer.aiService) {
        self.service = service
        monitor.pathUpdateHandler = { [weak self] path in
            let offline = path.status != .satisfied
            Task { @MainActor [weak self] in self?.isOffline = offline }
        }
        monitor.start(queue: DispatchQueue(label: "batch-import.network"))
    }

    deinit { monitor.cancel() }

    // MARK: - 狀態統計

    var remainingSlots: Int { max(0, Self.maxPhotos - items.count) }
    var total: Int { items.count }
    var finishedCount: Int {
        items.filter {
            if $0.isCheckingSimilar { return false }
            switch $0.status {
            case .ready, .failed, .duplicate, .labelOnly: return true
            default: return false
            }
        }.count
    }
    var isWorking: Bool {
        items.contains {
            if $0.isCheckingSimilar { return true }
            switch $0.status {
            case .loading, .queued, .analyzing: return true
            default: return false
            }
        }
    }
    var failedCount: Int { items.filter { if case .failed = $0.status { true } else { false } }.count }
    var savableItems: [Item] { items.filter(\.isSavable) }
    /// 離開頁面時需要警告：還有尚未存入的內容
    var hasUnsavedWork: Bool { !items.isEmpty }

    // MARK: - 加入照片

    func add(_ selected: [PhotosPickerItem], existingGarments: [Garment]) {
        let accepted = Array(selected.prefix(remainingSlots))
        guard !accepted.isEmpty else { return }
        wardrobe = existingGarments
        if existingHashes == nil {
            // 衣櫃既有照片的雜湊，用來提示重複；只算一次，在背景計算
            let datas = existingGarments.compactMap(\.imageData)
            existingHashes = []
            Task {
                let hashes = await Task.detached { Set(datas.map(Self.hash)) }.value
                self.existingHashes = hashes
                self.recheckDuplicates()
            }
        }
        for pickerItem in accepted {
            var item = Item()
            item.status = .loading
            items.append(item)
            pickerItems[item.id] = pickerItem
            load(item.id)
        }
    }

    private func load(_ id: UUID) {
        guard let pickerItem = pickerItems[id] else { return }
        tasks[id] = Task {
            do {
                let data = try await ImageService.load(pickerItem)
                let hash = Self.hash(data)
                let thumb = ImageService.matchingThumbnail(from: data, key: hash).flatMap(UIImage.init(data:))
                guard !Task.isCancelled, let index = indexOf(id) else { return }
                items[index].imageData = data
                items[index].hash = hash
                items[index].thumbnail = thumb
                if let kind = duplicateKind(of: index) {
                    items[index].status = .duplicate(kind)
                } else {
                    enqueue(id)
                }
            } catch {
                guard !Task.isCancelled, let index = indexOf(id) else { return }
                items[index].status = .failed(error.localizedDescription)
            }
        }
    }

    private func duplicateKind(of index: Int) -> DuplicateKind? {
        guard let hash = items[index].hash else { return nil }
        if existingHashes?.contains(hash) == true { return .inWardrobe }
        let earlier = items[..<index].contains { $0.hash == hash }
        return earlier ? .inBatch : nil
    }

    /// 衣櫃雜湊算完之後，補標示已經在排隊或辨識中的重複照片
    private func recheckDuplicates() {
        for index in items.indices {
            guard items[index].hash != nil, existingHashes?.contains(items[index].hash!) == true else { continue }
            switch items[index].status {
            case .queued:
                queue.removeAll { $0 == items[index].id }
                items[index].status = .duplicate(.inWardrobe)
            case .ready, .failed, .duplicate, .labelOnly, .loading, .analyzing:
                break
            }
        }
    }

    // MARK: - AI 辨識（並行上限、自動重試）

    private func enqueue(_ id: UUID) {
        guard let index = indexOf(id) else { return }
        items[index].status = .queued
        queue.append(id)
        pump()
    }

    private func pump() {
        while running < Self.concurrency, !queue.isEmpty {
            let id = queue.removeFirst()
            guard let index = indexOf(id), items[index].status == .queued else { continue }
            running += 1
            items[index].status = .analyzing
            tasks[id] = Task { await analyze(id) }
        }
    }

    private func analyze(_ id: UUID) async {
        defer {
            running -= 1
            pump()
        }
        while true {
            guard let index = indexOf(id), let data = items[index].imageData else { return }
            if isOffline {
                items[index].status = .failed(AIError.network.localizedDescription)
                return
            }
            do {
                let result = try await service.analyzeBatchPhoto(imageData: data)
                guard !Task.isCancelled, let index = indexOf(id) else { return }
                apply(result, to: index)
                return
            } catch {
                guard !Task.isCancelled, let index = indexOf(id) else { return }
                items[index].attempts += 1
                let transient: Bool
                switch error as? AIError {
                case .timeout, .service, .network: transient = true
                default: transient = false
                }
                if transient, items[index].attempts <= Self.autoRetries {
                    try? await Task.sleep(for: .seconds(2))
                    continue
                }
                items[index].status = .failed(error.localizedDescription)
                return
            }
        }
    }

    private func apply(_ result: BatchGarmentResult, to index: Int) {
        // 洗標不能單獨成為衣物：不建立衣物資料，請使用者改用 Scan 綁定衣服
        if result.isLabelOnly == true {
            items[index].status = .labelOnly
            return
        }
        let type = MaterialType.classify(result.predictedMaterial)
        items[index].name = result.name
        items[index].category = result.category
        items[index].color = result.color
        items[index].season = result.season
        items[index].material = type
        items[index].customMaterial = type == .other ? result.predictedMaterial : ""
        items[index].materialConfirmed = false
        items[index].hasCareLabel = result.hasCareLabel
        items[index].careLabelText = result.careLabelText
        items[index].status = .ready
        checkSimilar(items[index].id)
    }

    /// 辨識完成後，用與 Scan、手動新增相同的判斷檢查衣櫃是否已有類似的衣服；
    /// 有的話標示疑似重複並預設不匯入（沒有候選就不會呼叫 AI，沒網路時只用本機規則）
    private func checkSimilar(_ id: UUID) {
        guard let index = indexOf(id), !items[index].forceImport, !wardrobe.isEmpty else { return }
        items[index].isCheckingSimilar = true
        let probe = DuplicateProbe(
            name: items[index].name,
            category: items[index].category,
            color: items[index].color,
            photo: items[index].imageData
        )
        let garments = wardrobe
        let allowAI = !isOffline
        tasks[id] = Task {
            // 相同照片已在載入時比對過，這裡只看名稱／類別／顏色與視覺相似
            let matches = await DuplicateDetector.find(
                probe, in: garments, checkPhotoHash: false, allowAI: allowAI, service: service
            )
            guard !Task.isCancelled, let index = indexOf(id) else { return }
            items[index].isCheckingSimilar = false
            if !matches.isEmpty {
                items[index].similar = matches
                items[index].status = .duplicate(.similar)
            }
        }
    }

    func retry(_ id: UUID) {
        guard let index = indexOf(id) else { return }
        guard case .failed = items[index].status else { return }
        items[index].attempts = 0
        if items[index].imageData == nil {
            items[index].status = .loading
            load(id)
        } else {
            enqueue(id)
        }
    }

    func retryAllFailed() {
        for item in items { retry(item.id) }
    }

    /// 重複照片仍要匯入：照一般流程送 AI 辨識
    func importAnyway(_ id: UUID) {
        guard let index = indexOf(id), case .duplicate(let kind) = items[index].status else { return }
        items[index].forceImport = true
        if kind == .similar {
            // 已經辨識完成，直接回到可匯入狀態
            items[index].similar = []
            items[index].status = .ready
        } else {
            enqueue(id)
        }
    }

    func remove(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        pickerItems[id] = nil
        queue.removeAll { $0 == id }
        items.removeAll { $0.id == id }
    }

    /// 離開頁面：取消所有進行中的辨識，不寫入任何資料
    func cancelAll() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        queue.removeAll()
    }

    // MARK: - 儲存

    /// 一次存入所有已確認的項目；失敗時整批回復並保留清單
    func save(uid: String, context: ModelContext) -> Bool {
        let toSave = savableItems
        guard !toSave.isEmpty else { return false }
        for item in toSave {
            let custom = item.customMaterial.trimmingCharacters(in: .whitespaces)
            let material = item.material == .other && !custom.isEmpty ? custom : item.material.rawValue
            let garment = Garment(
                ownerUID: uid,
                name: item.name.trimmingCharacters(in: .whitespaces),
                category: item.category,
                imageData: item.imageData,
                material: material,
                materialConfirmed: item.materialConfirmed && item.material != .unknown,
                color: item.color.isEmpty ? nil : item.color,
                season: item.season == Constants.seasons[0] ? nil : item.season,
                hasCareLabel: item.hasCareLabel,
                careLabelText: item.hasCareLabel && !item.careLabelText.isEmpty ? item.careLabelText : nil
            )
            context.insert(garment)
        }
        do {
            try context.save()
            items.removeAll()
            return true
        } catch {
            context.rollback()
            saveError = String(localized: "儲存失敗，清單已保留，請重試。")
            return false
        }
    }

    // MARK: - 工具

    private func indexOf(_ id: UUID) -> Int? { items.firstIndex { $0.id == id } }

    nonisolated private static func hash(_ data: Data) -> String {
        DuplicateDetector.fingerprint(data)
    }
}
