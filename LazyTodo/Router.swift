import SwiftUI

/// 小工具／捷徑打開 App 時的導覽。
final class AppRouter: ObservableObject {
    // 底部四個分頁的編號
    static let today = 0, todos = 1, calendar = 2, notes = 3

    @Published var tab = AppRouter.today
    @Published var quickTick = 0
}
