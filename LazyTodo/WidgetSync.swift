import Foundation
import SwiftData
import WidgetKit

/// 把「未完成的待辦」標題寫進 App Group，讓（目前還是舊版的）小工具讀得到。
enum WidgetSync {
    @MainActor
    static func refresh(_ context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<TodoItem>(sortBy: [SortDescriptor(\.dueDate)]))) ?? []
        let titles = all.filter { !$0.isDone }.map { $0.title }
        SharedStore.saveItems(Array(titles.prefix(10)))
        WidgetCenter.shared.reloadAllTimelines()
    }
}
