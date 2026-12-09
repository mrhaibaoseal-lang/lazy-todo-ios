import Foundation

/// App 和小工具共用的資料存取（兩個 target 都會編譯這個檔案）。
enum SharedStore {
    /// FlareStore 憑證只支援這 5 個固定的 App Group，不能自訂。
    static let candidateGroupIDs = (1...5).map { "group.81c139ae9a27a7f8.\($0)" }

    /// 依序測試，取第一個容器可用的；全部失敗時回傳第一個（containerURL 會是 nil，診斷區會顯示失敗）。
    static let appGroupID: String = {
        for id in candidateGroupIDs
        where FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) != nil {
            return id
        }
        return candidateGroupIDs[0]
    }()

    /// 不同 App 可能共用同一個 group，key 一律加上 App 專屬前綴避免互相覆蓋。
    private static let prefix = "lazytodo."
    static let itemsKey = prefix + "items"                 // JSON 字串陣列，最新的在最前面
    static let lastActionKey = prefix + "lastNotificationAction"
    static let diagProbeKey = prefix + "diagProbe"

    /// App Group 容器；簽名沒帶到 App Group 時會是 nil。
    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    static var defaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    static func loadItems() -> [String] {
        guard let text = defaults?.string(forKey: itemsKey),
              let data = text.data(using: .utf8),
              let items = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return items
    }

    static func saveItems(_ items: [String]) {
        guard let data = try? JSONEncoder().encode(items),
              let text = String(data: data, encoding: .utf8)
        else { return }
        defaults?.set(text, forKey: itemsKey)
    }

    static func loadLastAction() -> String {
        defaults?.string(forKey: lastActionKey) ?? ""
    }

    static func saveLastAction(_ text: String) {
        defaults?.set(text, forKey: lastActionKey)
    }
}
