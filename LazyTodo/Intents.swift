import AppIntents
import SwiftData

/// 「記一筆」：可以放進捷徑、動作按鈕、Siri，說一句話就收進來（自動猜抽屜、抓日期）。
struct QuickNoteIntent: AppIntent {
    static var title: LocalizedStringResource = "記一筆"
    static var description = IntentDescription("把一句話收進懶人待辦，會自動猜抽屜、抓日期。")

    @Parameter(title: "內容", requestValueDialog: IntentDialog("要記什麼？"))
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let ctx = ModelContext(Persistence.shared)
        DrawerDefaults.seedIfNeeded(ctx)
        let outcome = Capture.save(text: text, in: ctx)
        WidgetSync.refresh(ctx)
        if let todo = outcome.todo, let due = todo.dueDate {
            return .result(dialog: IntentDialog("已加入待辦・\(DateText.relative(due))"))
        }
        if let note = outcome.note {
            return .result(dialog: IntentDialog("已存進「\(note.drawer.displayName)」"))
        }
        return .result(dialog: IntentDialog("已記下"))
    }
}

struct LazyTodoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: QuickNoteIntent(),
            phrases: ["用 \(.applicationName) 記一筆"],
            shortTitle: "記一筆",
            systemImageName: "square.and.pencil"
        )
    }
}
