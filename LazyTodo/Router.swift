import SwiftUI

/// 小工具／捷徑打開 App 時的導覽。
final class AppRouter: ObservableObject {
    // 底部四個分頁的編號
    static let today = 0, todos = 1, calendar = 2, notes = 3

    @Published var tab = AppRouter.today
    @Published var quickTick = 0
    /// lazytodo://inbox：今日頁捲到最上面（AI 收件匣的待確認／剛匯入卡）
    @Published var inboxTick = 0
    /// 小工具點日期：行事曆頁跳到這天（處理完設回 nil）
    @Published var calendarDay: Date?

    /// "2026-12-15" → 當地那天 0 點
    static func parseDay(_ s: String) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    /// lazytodo:// 連結要去哪。只導航：不帶 token、不帶資料，也不會觸發確認或刪除。
    enum Link: Equatable {
        case home            // 未知或格式錯誤的連結：只開首頁
        case today
        case inbox           // AI 寫入後的「打開 App」連結
        case quick
        case todos
        case calendar(Date?)
        case classroom(camera: Bool)
        case note(UUID)
        case backup          // 新版本通知：先自動備份，再去 Feather 更新（備份只是複製，不會改資料）
    }

    static func link(for url: URL) -> Link {
        guard url.scheme?.lowercased() == "lazytodo" else { return .home }
        let last = url.pathComponents.filter { $0 != "/" }.last ?? ""
        switch url.host?.lowercased() {
        case "inbox": return .inbox
        case "today": return .today
        case "quick": return .quick
        case "todos": return .todos
        case "calendar": return .calendar(parseDay(last))
        case "class": return .classroom(camera: last == "camera")
        case "backup": return .backup
        case "note":
            guard let id = UUID(uuidString: last) else { return .home }
            return .note(id)
        default: return .home
        }
    }
}
