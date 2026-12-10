import Foundation
import ActivityKit
import AppIntents

/// 課堂模式的即時動態（動態島／鎖定畫面）。App 和小工具兩個 target 都編譯這個檔案。
struct ClassActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var since: Date          // 計時起點（＝現在 − 已錄秒數），畫面用 Text(timerInterval:) 自己跳
        var paused: Bool
        var elapsed: Double      // 暫停時顯示固定的秒數
        var stars: Int
        var photos: Int
    }

    var courseName: String
}

/// 即時動態上的按鈕／捷徑按下去時，先把時間記在 App Group，錄音那邊每半秒收一次。
/// （LiveActivityIntent 在 App 的程序裡執行，但這個型別小工具也要編譯，所以不直接碰錄音程式。）
enum ClassBridge {
    static let starsKey = "lazytodo.class.pendingStars"

    static var store: UserDefaults { SharedStore.defaults ?? .standard }

    static func addStar(at date: Date = Date()) {
        var list = store.array(forKey: starsKey) as? [Double] ?? []
        list.append(date.timeIntervalSince1970)
        store.set(list, forKey: starsKey)
    }

    /// 取走所有還沒處理的 ★（取完就清空）。
    static func takeStars() -> [Date] {
        let list = store.array(forKey: starsKey) as? [Double] ?? []
        guard !list.isEmpty else { return [] }
        store.removeObject(forKey: starsKey)
        return list.map { Date(timeIntervalSince1970: $0) }
    }
}

/// 「★ 重點」：不用打開 App，記下現在這個時間點。動態島按鈕、捷徑、動作按鈕都能用。
struct ClassStarIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "上課標重點"
    static var description = IntentDescription("上課錄音時，記下現在這個時間點是重點。")

    init() {}

    func perform() async throws -> some IntentResult {
        ClassBridge.addStar()
        return .result()
    }
}
