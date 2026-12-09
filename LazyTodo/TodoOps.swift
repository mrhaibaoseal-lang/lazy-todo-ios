import Foundation
import SwiftData

/// 待辦的操作：完成（重複的會產生下一次）、延一天、預設清單。
enum TodoOps {
    @MainActor
    static func setDone(_ todo: TodoItem, _ done: Bool, in context: ModelContext) {
        guard todo.isDone != done else { return }
        todo.isDone = done
        todo.doneAt = done ? Date() : nil
        if done, todo.rule.isRepeating, !todo.repeatSpawned {
            todo.repeatSpawned = true
            spawnNext(from: todo, in: context)
        }
        try? context.save()
        WidgetSync.refresh(context)
        Task { await ReviewScheduler.reschedule(context) }
    }

    /// 重複待辦：產生下一次（日期往後推，推到今天或以後）。
    @MainActor
    private static func spawnNext(from t: TodoItem, in context: ModelContext) {
        let cal = Calendar.current
        let startToday = cal.startOfDay(for: Date())
        var base = t.dueDate ?? startToday
        guard var next = t.rule.next(after: base) else { return }
        var guardCount = 0
        while next < startToday, guardCount < 400, let n = t.rule.next(after: next) {
            next = n
            guardCount += 1
        }
        base = next
        let copy = TodoItem(title: t.title, dueDate: base, hasTime: t.hasTime)
        copy.notes = t.notes
        copy.isFlagged = t.isFlagged
        copy.list = t.list
        copy.repeatRule = t.repeatRule
        copy.remindOffsets = t.remindOffsets
        copy.subtasks = t.subtasks.map { TodoSubtask(title: $0.title, done: false) }
        copy.projectID = t.projectID
        copy.sourceNoteID = t.sourceNoteID
        copy.showInCalendar = t.showInCalendar
        context.insert(copy)
    }

    @MainActor
    static func snooze(_ todo: TodoItem, days: Int = 1, in context: ModelContext) {
        let cal = Calendar.current
        let from = max(todo.dueDate ?? Date(), cal.startOfDay(for: Date()))
        let target = cal.date(byAdding: .day, value: days, to: from) ?? from
        if todo.hasTime, let d = todo.dueDate {
            let c = cal.dateComponents([.hour, .minute], from: d)
            todo.dueDate = cal.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: target)
        } else {
            todo.dueDate = cal.startOfDay(for: target)
        }
        try? context.save()
        WidgetSync.refresh(context)
        Task { await ReviewScheduler.reschedule(context) }
    }

    @MainActor
    static func moveToToday(_ todos: [TodoItem], in context: ModelContext) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        for t in todos {
            if t.hasTime, let d = t.dueDate {
                let c = cal.dateComponents([.hour, .minute], from: d)
                t.dueDate = cal.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: today)
            } else {
                t.dueDate = today
            }
        }
        try? context.save()
        WidgetSync.refresh(context)
        Task { await ReviewScheduler.reschedule(context) }
    }

    @MainActor
    static func delete(_ todo: TodoItem, in context: ModelContext, after delay: Double = 0.35) {
        delete([todo], in: context, after: delay)
    }

    /// 等長按選單／滑動刪除的動畫收起來再真的刪，畫面才不會讀到已刪的待辦（會閃退）。
    @MainActor
    static func delete(_ todos: [TodoItem], in context: ModelContext, after delay: Double = 0.35) {
        let run = {
            for t in todos where !t.isGone { context.delete(t) }
            try? context.save()
            WidgetSync.refresh(context)
            Task { await ReviewScheduler.reschedule(context) }
        }
        // 滑動刪除（delay 0）要馬上刪，列表的刪除動畫才不會跳回來
        if delay <= 0 { run() } else { DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: run) }
    }

    // MARK: - 預設清單

    private static let seededKey = "lazytodo.todoListsSeeded"

    @MainActor
    static func seedListsIfNeeded(_ context: ModelContext) {
        guard !UserDefaults.standard.bool(forKey: seededKey) else { return }
        let count = (try? context.fetchCount(FetchDescriptor<TodoList>())) ?? 0
        UserDefaults.standard.set(true, forKey: seededKey)
        guard count == 0 else { return }
        let specs: [(String, String, String)] = [
            ("學校", "blue", "emoji:books"),
            ("拍片", "purple", "emoji:clapper"),
            ("生活", "green", "emoji:house"),
            ("要買", "orange", "emoji:shopping_bags"),
        ]
        for (i, s) in specs.enumerated() {
            context.insert(TodoList(name: s.0, colorKey: s.1, icon: s.2, sortIndex: i))
        }
        try? context.save()
    }
}

extension TodoItem {
    var isOverdue: Bool {
        guard let d = dueDate, !isDone else { return false }
        if hasTime { return d < Date() }
        return d < Calendar.current.startOfDay(for: Date())
    }
}
