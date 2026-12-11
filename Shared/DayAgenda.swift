import Foundation
import SwiftData
import UserNotifications
import WidgetKit

/// 某天有哪些事（待辦＋專案里程碑＋專案期限）。規則和行事曆頁一樣：
/// 待辦要有日期且「顯示在行事曆」；里程碑、期限只算還沒完成的專案。筆記日期不算。
/// 小工具「本週＋本月」用它；只回傳簡單的值，小工具不用抓著 SwiftData 物件。
enum DayAgenda {
    enum Kind: String { case todo, milestone, deadline }

    struct Item: Identifiable, Hashable {
        let id: UUID
        let kind: Kind
        let title: String
        let colorKey: String?    // nil＝待辦沒有清單（用橘色）
        let done: Bool
        let date: Date
        let hasTime: Bool
        var subtitle: String? = nil   // 清單名稱／專案名稱
    }

    /// 週一開頭的日曆（App 的行事曆頁也是週一開頭）。
    static var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }

    /// 這一週（週一到週日）的 7 天。
    static func week(containing d: Date) -> [Date] {
        let cal = calendar
        let start = cal.dateInterval(of: .weekOfYear, for: d)?.start ?? cal.startOfDay(for: d)
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    /// 月曆要畫的格子：從這個月第一天那週的週一，到最後一天那週的週日（5 或 6 排）。
    static func monthGrid(containing d: Date) -> [Date] {
        let cal = calendar
        guard let month = cal.dateInterval(of: .month, for: d),
              let first = cal.dateInterval(of: .weekOfYear, for: month.start)?.start,
              let lastDay = cal.date(byAdding: .day, value: -1, to: month.end),
              let last = cal.dateInterval(of: .weekOfYear, for: lastDay)?.end else { return [] }
        var days: [Date] = []
        var cur = first
        while cur < last, days.count < 42 {
            days.append(cur)
            cur = cal.date(byAdding: .day, value: 1, to: cur) ?? last
        }
        return days
    }

    /// 把 [from, to) 之間的事依天分組（key＝當天 0 點），每天裡沒完成的排前面、再依時間。
    static func items(from: Date, to: Date, in context: ModelContext) -> [Date: [Item]] {
        let cal = calendar
        var out: [Date: [Item]] = [:]
        func add(_ it: Item) { out[cal.startOfDay(for: it.date), default: []].append(it) }

        let todoDesc = FetchDescriptor<TodoItem>(predicate: #Predicate { t in
            t.showInCalendar && t.dueDate != nil
        })
        for t in (try? context.fetch(todoDesc)) ?? [] {
            guard let d = t.dueDate, d >= from, d < to else { continue }
            add(Item(id: t.id, kind: .todo, title: t.title, colorKey: t.list?.colorKey,
                     done: t.isDone, date: d, hasTime: t.hasTime, subtitle: t.list?.name))
        }
        let projDesc = FetchDescriptor<Project>(predicate: #Predicate { !$0.finished })
        for p in (try? context.fetch(projDesc)) ?? [] {
            for m in p.liveMilestones where m.date >= from && m.date < to {
                add(Item(id: m.id, kind: .milestone, title: m.title, colorKey: p.colorKey,
                         done: m.done, date: m.date, hasTime: false, subtitle: p.name))
            }
            if let dl = p.deadline, dl >= from, dl < to {
                add(Item(id: p.id, kind: .deadline, title: "\(p.name) \(p.deadlineLabel)", colorKey: p.colorKey,
                         done: false, date: dl, hasTime: false, subtitle: "期限"))
            }
        }
        for k in out.keys {
            out[k]?.sort { a, b in
                if a.done != b.done { return !a.done }
                if a.hasTime != b.hasTime { return a.hasTime }
                return a.date < b.date
            }
        }
        return out
    }

    /// 沒完成、日期在今天以前的待辦件數（小工具標「逾期」）。
    static func overdueCount(before day: Date, in context: ModelContext) -> Int {
        let desc = FetchDescriptor<TodoItem>(predicate: #Predicate { t in
            !t.isDone && t.dueDate != nil
        })
        return ((try? context.fetch(desc)) ?? []).filter { ($0.dueDate ?? day) < day }.count
    }
}

/// 小工具上直接打勾：小工具先把待辦改成完成（畫面馬上變），再把「哪件、改成什麼」記在 App Group；
/// 重複待辦的下一次和提醒重排，等 App 回到前景時由 `TodoOps.applyWidgetToggles` 補做。
enum WidgetToggles {
    private static let key = "lazytodo.widgetToggles"   // [uuid: Bool]

    /// 小工具裡呼叫：切換一件待辦的完成狀態。
    @MainActor
    static func toggle(_ id: UUID) async {
        let ctx = ModelContext(Persistence.shared)
        var d = FetchDescriptor<TodoItem>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        guard let t = (try? ctx.fetch(d))?.first else { return }
        let done = !t.isDone
        t.isDone = done
        t.doneAt = done ? Date() : nil
        try? ctx.save()
        record(id, done: done)
        if done {
            // App 沒開也別再響這件的提醒（取消完成的話，等 App 打開重排）
            let center = UNUserNotificationCenter.current()
            let ids = await center.pendingNotificationRequests()
                .filter { ($0.content.userInfo["todoID"] as? String) == id.uuidString }
                .map(\.identifier)
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
    }

    static func record(_ id: UUID, done: Bool) {
        guard let ud = SharedStore.defaults else { return }
        var all = ud.dictionary(forKey: key) as? [String: Bool] ?? [:]
        all[id.uuidString] = done
        ud.set(all, forKey: key)
    }

    /// App 裡呼叫：拿出所有還沒處理的切換並清空。
    static func drain() -> [UUID: Bool] {
        guard let ud = SharedStore.defaults,
              let all = ud.dictionary(forKey: key) as? [String: Bool], !all.isEmpty else { return [:] }
        ud.removeObject(forKey: key)
        var out: [UUID: Bool] = [:]
        for (k, v) in all { if let id = UUID(uuidString: k) { out[id] = v } }
        return out
    }
}
