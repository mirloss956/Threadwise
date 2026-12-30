import CryptoKit
import Foundation
import Network
import os

/// 要新增的衣物資料（尚未存入）
struct DuplicateProbe {
    var name: String
    var category: String
    var color: String
    /// 已壓縮的衣物照片；沒有照片時只能用文字規則比對
    var photo: Data?
}

/// 衣櫃中疑似重複的衣物
struct DuplicateMatch: Identifiable {
    enum Reason { case samePhoto, similar }

    let garment: Garment
    var reason: Reason
    var confidence: Int
    var id: UUID { garment.id }
}

/// 新增衣物時的重複偵測，Scan、手動新增與批次匯入共用同一套判斷。
/// 第一層：本機規則（相同照片指紋、名稱／類別／顏色相近），不花 API 費用。
/// 第二層：只有第一層找到候選、有照片、且有網路時，才把新照片與最多 5 件候選的縮圖送 Gemini 視覺確認；
/// AI 失敗或沒網路時退回本機規則的結果。只做提醒，不會合併或阻擋。
enum DuplicateDetector {
    static let maxShown = 3
    static let maxAICandidates = 5

    /// 照片指紋（SHA-256）；批次匯入也用它判斷相同照片
    nonisolated static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// - Parameters:
    ///   - checkPhotoHash: 是否比對相同照片；批次匯入已在載入時比對過，傳 false 避免重算
    ///   - allowAI: nil 表示自動依網路狀態決定
    @MainActor
    static func find(
        _ probe: DuplicateProbe,
        in wardrobe: [Garment],
        checkPhotoHash: Bool = true,
        allowAI: Bool? = nil,
        service: FabricAIService = AppContainer.aiService
    ) async -> [DuplicateMatch] {
        guard !wardrobe.isEmpty else { return [] }

        // 相同照片：指紋一致就是同一張，直接回報，不必再問 AI
        var probeHash: String?
        if let photo = probe.photo {
            let stored = checkPhotoHash ? wardrobe.compactMap { garment in garment.imageData.map { (garment.id, $0) } } : []
            let result = await Task.detached(priority: .userInitiated) { () -> (String, Set<UUID>) in
                let hash = DuplicateDetector.fingerprint(photo)
                let same = stored.filter { DuplicateDetector.fingerprint($0.1) == hash }.map { $0.0 }
                return (hash, Set(same))
            }.value
            probeHash = result.0
            if !result.1.isEmpty {
                return wardrobe.filter { result.1.contains($0.id) }
                    .prefix(maxShown)
                    .map { DuplicateMatch(garment: $0, reason: .samePhoto, confidence: 100) }
            }
        }

        // 本機規則：名稱／類別／顏色相近的候選
        let candidates = wardrobe
            .compactMap { garment -> (garment: Garment, score: Double)? in
                guard let score = similarity(probe, to: garment) else { return nil }
                return (garment, score)
            }
            .sorted { $0.score > $1.score }
            .prefix(maxAICandidates)
        guard !candidates.isEmpty else { return [] }
        let local = candidates.prefix(maxShown).map {
            DuplicateMatch(garment: $0.garment, reason: .similar, confidence: Int($0.score * 100))
        }

        // AI 視覺確認：只有本機候選才會呼叫
        guard let photo = probe.photo, let hash = probeHash else { return local }
        let online: Bool
        if let allowAI { online = allowAI } else { online = await NetworkStatus.isOnline() }
        guard online else { return local }

        let garments = candidates.map { $0.garment }
        let sources = garments.map { (key: "\($0.id.uuidString)-\($0.updatedAt.timeIntervalSince1970)", data: $0.imageData) }
        let thumbnails = await Task.detached(priority: .userInitiated) { () -> (Data?, [Data?]) in
            (
                ImageService.matchingThumbnail(from: photo, key: hash),
                sources.map { source in source.data.flatMap { ImageService.matchingThumbnail(from: $0, key: source.key) } }
            )
        }.value
        guard let probeThumbnail = thumbnails.0 else { return local }
        let entries = garments.enumerated().map { index, garment in
            WardrobeEntry(
                name: garment.name,
                category: garment.category,
                color: garment.color ?? "未填",
                material: MaterialType.displayName(for: garment.material),
                thumbnail: thumbnails.1[index]
            )
        }
        do {
            let confirmed = try await service.confirmDuplicateGarments(
                imageData: probeThumbnail,
                name: probe.name,
                category: probe.category,
                color: probe.color,
                candidates: entries
            )
            return confirmed
                .filter { $0.confidence >= Constants.duplicateMinConfidence && garments.indices.contains($0.index) }
                .sorted { $0.confidence > $1.confidence }
                .prefix(maxShown)
                .map { DuplicateMatch(garment: garments[$0.index], reason: .similar, confidence: $0.confidence) }
        } catch {
            return local
        }
    }

    // MARK: - 本機規則

    /// 類別相同，且名稱很像，或名稱有點像而且顏色相近，才算候選；回傳 0–1 的相似分數
    @MainActor
    private static func similarity(_ probe: DuplicateProbe, to garment: Garment) -> Double? {
        guard probe.category == garment.category else { return nil }
        let name = nameSimilarity(probe.name, garment.name)
        let colorMatches = colorsMatch(probe.color, garment.color ?? "")
        guard name >= 0.6 || (colorMatches && name >= 0.35) else { return nil }
        return min(1, name * 0.7 + (colorMatches ? 0.3 : 0))
    }

    nonisolated static func normalized(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map { Character($0) })
    }

    /// 名稱相似度 0–1：完全相同為 1，互相包含至少 0.8，否則用相鄰兩字的 Dice 係數
    nonisolated static func nameSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let a = normalized(lhs), b = normalized(rhs)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 1 }
        let dice = diceCoefficient(a, b)
        if min(a.count, b.count) >= 2, a.contains(b) || b.contains(a) { return max(dice, 0.8) }
        return dice
    }

    nonisolated private static func diceCoefficient(_ a: String, _ b: String) -> Double {
        func bigrams(_ text: String) -> [String: Int] {
            let chars = Array(text)
            guard chars.count > 1 else { return [text: 1] }
            var result: [String: Int] = [:]
            for index in 0..<(chars.count - 1) { result[String(chars[index...index + 1]), default: 0] += 1 }
            return result
        }
        let left = bigrams(a), right = bigrams(b)
        let overlap = left.reduce(0) { $0 + min($1.value, right[$1.key] ?? 0) }
        let total = left.values.reduce(0, +) + right.values.reduce(0, +)
        return total == 0 ? 0 : Double(2 * overlap) / Double(total)
    }

    /// 顏色相同或互相包含（例如「酒紅」與「酒紅色」）；任一邊沒填就視為無法比對
    nonisolated static func colorsMatch(_ lhs: String, _ rhs: String) -> Bool {
        let a = normalized(lhs), b = normalized(rhs)
        guard !a.isEmpty, !b.isEmpty else { return false }
        return a == b || a.contains(b) || b.contains(a)
    }
}

/// 一次性查詢目前是否有網路，用來決定要不要呼叫 AI
enum NetworkStatus {
    static func isOnline() async -> Bool {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let finished = OSAllocatedUnfairLock(initialState: false)
            monitor.pathUpdateHandler = { path in
                let isFirst = finished.withLock { done -> Bool in
                    if done { return false }
                    done = true
                    return true
                }
                guard isFirst else { return }
                monitor.cancel()
                continuation.resume(returning: path.status == .satisfied)
            }
            monitor.start(queue: DispatchQueue(label: "duplicate-check.network"))
        }
    }
}
