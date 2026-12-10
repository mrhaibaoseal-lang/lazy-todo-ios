import Foundation

/// 分享選單選「記成一筆花費」的收據照片檔名：App 回前景時讀出來做文字辨識＋確認頁。
enum PendingReceipts {
    static let key = "lazytodo.pendingReceipts"

    static var all: [String] {
        get { SharedStore.defaults?.stringArray(forKey: key) ?? UserDefaults.standard.stringArray(forKey: key) ?? [] }
        set {
            if let d = SharedStore.defaults { d.set(newValue, forKey: key) } else { UserDefaults.standard.set(newValue, forKey: key) }
        }
    }

    static func add(_ name: String) { all = all + [name] }

    /// 拿出第一張（拿了就從清單移除）。
    static func popFirst() -> String? {
        var a = all
        guard !a.isEmpty else { return nil }
        let first = a.removeFirst()
        all = a
        return first
    }
}
