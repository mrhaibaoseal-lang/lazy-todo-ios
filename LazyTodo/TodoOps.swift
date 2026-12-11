import Foundation
import SwiftData

/// 待辦的操作：完成（重複的會產生下一次）、延一天、預設清單。
enum TodoOps {
    @MainActor
    static func setDone(_ todo: TodoItem, _ done: Bool, in context: ModelContext) {
        guard todo.isDone != done else { return }
        todo.isDone = done
        todo.doneAt = done ? Date() : nil
        followUp(todo, done, in: context)
        try? context.save()
        WidgetSync.refresh(context)
        Task { await ReviewScheduler.reschedule(context) }
    }

    /// 完成／取消完成之後的連帶動作：重複待辦產生或收回下一次。
    @MainActor
    private static func followUp(_ todo: TodoItem, _ done: Bool, in context: ModelContext) {
        if done, todo.rule.isRepeating, !todo.repeatSpawned {
            todo.repeatSpawned = true
            todo.spawnedNextID = spawnNext(from: todo, in: context)?.id
        } else if !done, todo.repeatSpawned {
            reclaimNext(of: todo, in: context)
        }
    }

    /// 小工具上打勾過的待辦：App 回前景時補做重複待辦的下一次（提醒由呼叫端接著重排）。
    /// 小工具已經把 isDone 寫進資料庫，但 App 記憶體裡的可能還是舊的，所以這裡不看 isDone 有沒有變，直接套用。
    @MainActor
    static func applyWidgetToggles(_ context: ModelContext) {
        let toggles = WidgetToggles.drain()
        guard !toggles.isEmpty else { return }
        for (id, done) in toggles {
            var d = FetchDescriptor<TodoItem>(predicate: #Predicate { $0.id == id })
            d.fetchLimit = 1
            guard let todo = (try? context.fetch(d))?.first, !todo.isGone else { continue }
            if todo.isDone != done {
                todo.isDone = done
                todo.doneAt = done ? Date() : nil
            }
            followUp(todo, done, in: context)
        }
        try? context.save()
        WidgetSync.refresh(context)
    }

    /// 重複待辦：產生下一次（日期往後推，推到今天或以後）。
    /// 誤勾後取消：剛產生的下一次如果還沒被動過（沒完成、標題備註沒改、子項目沒勾），就收回，之後再勾會重新產生。
    /// 已經動過的下一次留著（使用者可能已經在用了）。
    @MainActor
    static func reclaimNext(of todo: TodoItem, in context: ModelContext) {
        guard let nid = todo.spawnedNextID else { return }
        var d = FetchDescriptor<TodoItem>(predicate: #Predicate { $0.id == nid })
        d.fetchLimit = 1
        guard let next = (try? context.fetch(d))?.first else {
            // 下一次已經被刪掉了：當作沒產生過
            todo.repeatSpawned = false
            todo.spawnedNextID = nil
            return
        }
        guard !next.isGone, !next.isDone, next.title == todo.title, next.notes == todo.notes,
              !next.subtasks.contains(where: \.done) else { return }
        context.delete(next)
        todo.repeatSpawned = false
        todo.spawnedNextID = nil
    }

    @MainActor
    @discardableResult
    private static func spawnNext(from t: TodoItem, in context: ModelContext) -> TodoItem? {
        let cal = Calendar.current
        let startToday = cal.startOfDay(for: Date())
        var base = t.dueDate ?? startToday
        guard var next = t.rule.next(after: base) else { return nil }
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
        return copy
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
