import Foundation
import SwiftData

/// 刪除衣物的單一入口：單件與批次刪除共用，確保行為一致。
/// - 照護指南、照護紀錄、布料分析由 Garment 的 cascade 規則一併刪除
/// - 與 OOTD 的連結（linkedGarments）由 SwiftData 自動解除
/// - OOTD 比對結果（outfitItems）只存衣物 id，這裡會一併清掉指向已刪衣物的 id
/// - 旅行打包清單只存 id 與名稱快照，本來就容許衣物被刪除，不需處理
enum GarmentDeletion {
    @MainActor
    static func delete(_ garments: [Garment], in context: ModelContext) throws {
        guard !garments.isEmpty else { return }
        let ids = Set(garments.map(\.id))
        let ownerUIDs = Set(garments.map(\.ownerUID))

        for uid in ownerUIDs {
            let entries = try context.fetch(
                FetchDescriptor<OutfitEntry>(predicate: #Predicate { $0.ownerUID == uid })
            )
            for entry in entries {
                guard var items = entry.outfitItems else { continue }
                var changed = false
                for index in items.indices {
                    if let linked = items[index].linkedGarmentID, ids.contains(linked) {
                        items[index].linkedGarmentID = nil
                        changed = true
                    }
                    let kept = items[index].candidateIDs.filter { !ids.contains($0) }
                    if kept.count != items[index].candidateIDs.count {
                        items[index].candidateIDs = kept
                        changed = true
                    }
                }
                if changed { entry.outfitItems = items }
            }
        }

        for garment in garments { context.delete(garment) }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}
