import Foundation
import SwiftData

@Model
final class CareRecord {
    var id: UUID
    var date: Date
    /// 顯示用摘要文字（並保留舊版單一欄位紀錄的相容性）
    var method: String
    var washingMethod: String?
    var dryingMethod: String?
    var otherMethods: [String] = []
    var note: String?
    var garment: Garment?

    init(
        date: Date,
        washingMethod: String? = nil,
        dryingMethod: String? = nil,
        otherMethods: [String] = [],
        method: String? = nil,
        note: String?
    ) {
        self.id = UUID()
        self.date = date
        self.washingMethod = washingMethod
        self.dryingMethod = dryingMethod
        self.otherMethods = otherMethods
        let summary = Self.formatSummary(
            washingMethod: washingMethod,
            dryingMethod: dryingMethod,
            otherMethods: otherMethods
        )
        self.method = summary.isEmpty ? (method ?? "") : summary
        self.note = note
    }

    /// 是否包含洗滌動作（相容舊版單一欄位紀錄）
    var includesWashing: Bool {
        if let washingMethod, !washingMethod.isEmpty {
            return true
        }
        if dryingMethod == nil && otherMethods.isEmpty {
            return Constants.legacyWashingMethods.contains(method)
        }
        return false
    }

    var displayMethod: String {
        let formatted = Self.formatSummary(
            washingMethod: washingMethod,
            dryingMethod: dryingMethod,
            otherMethods: otherMethods
        )
        return formatted.isEmpty ? method : formatted
    }

    /// 顯示用：把固定的洗滌方式名稱翻成目前語言，使用者自填的文字原樣保留
    var localizedMethod: String {
        displayMethod.split(separator: "・").map { String($0).localized }.joined(separator: "・")
    }

    static func formatSummary(
        washingMethod: String?,
        dryingMethod: String?,
        otherMethods: [String]
    ) -> String {
        let primary = [washingMethod, dryingMethod]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let extras = otherMethods
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return (primary + extras).joined(separator: "・")
    }
}
