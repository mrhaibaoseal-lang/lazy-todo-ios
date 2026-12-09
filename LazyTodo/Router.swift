import SwiftUI

/// 小工具／捷徑打開 App 時的導覽。
final class AppRouter: ObservableObject {
    @Published var tab = 0
    @Published var quickTick = 0
}
