import SwiftUI

/// 小工具／捷徑打開 App 時的導覽。
final class AppRouter: ObservableObject {
    // 底部四個分頁的編號
    static let today = 0, todos = 1, calendar = 2, notes = 3

    @Published var tab = AppRouter.today
    @Published var quickTick = 0
    /// 小工具點日期：行事曆頁跳到這天（處理完設回 nil）
    @Published var calendarDay: Date?

    /// "2026-12-15" → 當地那天 0 點
    static func parseDay(_ s: String) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }
}
