import Foundation
import SwiftData

/// 編輯中的筆記另存一份備份草稿（App 沙盒 Application Support/Drafts）。
/// 就算 App 在存檔前當機，下次打開同一則筆記也會把備份救回來。
enum DraftBackup {
    struct Draft: Codable {
        var title: String
        var blocks: [Block]
        var savedAt: Date
    }

    private static var dir: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let d = base.appendingPathComponent("Drafts", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    private static func url(_ id: UUID) -> URL? { dir?.appendingPathComponent(id.uuidString + ".json") }

    static func save(_ id: UUID, title: String, blocks: [Block]) {
        guard let u = url(id), let data = try? JSONEncoder().encode(Draft(title: title, blocks: blocks, savedAt: Date())) else { return }
        try? data.write(to: u, options: .atomic)
    }

    static func load(_ id: UUID) -> Draft? {
        guard let u = url(id), let data = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(Draft.self, from: data)
    }

    static func clear(_ id: UUID) {
        guard let u = url(id) else { return }
        try? FileManager.default.removeItem(at: u)
    }
}

extension PersistentModel {
    /// 已被刪除（或已不在資料庫裡）：這時再讀屬性會閃退，畫面要先檢查。
    var isGone: Bool { isDeleted || modelContext == nil }
}
