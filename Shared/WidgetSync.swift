import Foundation
import SwiftData
import WidgetKit

/// 資料有變動時，通知所有小工具重新讀取（小工具自己會從 App Group 的資料庫讀）。
enum WidgetSync {
    @MainActor
    static func refresh(_ context: ModelContext) {
        WidgetCenter.shared.reloadAllTimelines()
    }
}
