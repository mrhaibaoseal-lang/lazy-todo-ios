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

    // MARK: 時間／截止標示（大「週」今天清單、中「月」接下來共用）

    struct DueLabel: Equatable {
        let text: String
        let urgent: Bool     // 今天截止、或已過時間 → 小工具標紅
    }

    static func timeText(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    /// 這件事怎麼寫「時間或截止」。
    /// - 有時間的待辦：「14:30」（withDay 時前面加今天／明天／12/18）
    /// - 沒時間的待辦、專案期限：「今天截止」「明天截止」「12/18 截止」
    /// - 里程碑：「里程碑」
    /// withDay＝true（月小工具）日子晚於明天時再加「 · N 天後」。
    static func dueLabel(_ it: Item, now: Date, withDay: Bool = false) -> DueLabel {
        let cal = calendar
        let today = cal.startOfDay(for: now)
        let n = cal.dateComponents([.day], from: today, to: cal.startOfDay(for: it.date)).day ?? 0
        let word: String
        switch n {
        case 0: word = "今天"
        case 1: word = "明天"
        default: word = "\(cal.component(.month, from: it.date))/\(cal.component(.day, from: it.date))"
        }
        let tail = withDay && n >= 2 ? " · \(n) 天後" : ""
        let isDeadline = it.kind == .deadline || (it.kind == .todo && !it.hasTime)
        if isDeadline {
            return DueLabel(text: word + (n >= 2 ? " 截止" : "截止") + tail, urgent: n <= 0)
        }
        if it.kind == .todo {   // 有時間
            let t = timeText(it.date)
            return DueLabel(text: (withDay ? word + " " : "") + t + tail, urgent: it.date < now)
        }
        return DueLabel(text: (withDay ? word + " · " : "") + "里程碑" + tail, urgent: false)
    }

    /// 大「週」今天清單右邊的紅字：有時間的待辦寫「14:00」，其他（沒時間的待辦、里程碑、期限）一律「今天截止」。
    /// 不寫「里程碑」這種類型。只給今天的事用。
    static func todayTag(_ it: Item) -> String {
        it.kind == .todo && it.hasTime ? timeText(it.date) : "今天截止"
    }

    // MARK: 別忘了（明天截止的事、要帶的器材）

    /// 拍片筆記（今天或明天拍）還沒裝箱的器材；舊的勾選清單就用沒勾的。
    struct GearReminder: Identifiable, Hashable {
        let id: UUID            // 筆記 id
        let title: String
        let names: [String]
        let date: Date          // 拍攝日
        let isChecklist: Bool   // true＝舊的勾選清單
    }

    /// 今天、明天拍的拍片筆記，列出還要帶的東西（規則同拍前一天 18:00 的器材提醒）。
    static func gearReminders(now: Date, in context: ModelContext) -> [GearReminder] {
        let cal = calendar
        let today = cal.startOfDay(for: now)
        guard let end = cal.date(byAdding: .day, value: 2, to: today) else { return [] }
        let desc = FetchDescriptor<Note>(predicate: #Predicate { $0.dueDate != nil && !$0.archived })
        var out: [GearReminder] = []
        for n in (try? context.fetch(desc)) ?? [] {
            guard let due = n.dueDate, due >= today, due < end,
                  n.drawer?.hasRole(.film) ?? false else { continue }
            let bs = n.blocks
            let unpacked = bs.flattened
                .filter { $0.type == .gear && ($0.gear?.status ?? "need") == "need" && !$0.text.isEmpty }
                .map(\.text)
            let checks = bs.filter { $0.type == .todo && !$0.checked && !$0.text.isEmpty }.map(\.text)
            let names = unpacked.isEmpty ? checks : unpacked
            guard !names.isEmpty else { continue }
            out.append(GearReminder(id: n.id, title: n.headline, names: names, date: due, isChecklist: unpacked.isEmpty))
        }
        return out.sorted { $0.date < $1.date }
    }

    /// 「別忘了」區塊的一行。
    struct Reminder: Identifiable, Hashable {
        enum Kind: Hashable { case due, gear }
        let id: String
        let kind: Kind
        let text: String
        let tag: String
        let date: Date
        let noteID: UUID?
        /// 大「週」別忘了區塊的一行：「明天：器材單」「明天 08:00：開會」「明天拍片 · 帶 攝影機、腳架」
        let line: String
    }

    /// 明天截止的事＋要帶的器材，最多 limit 行：兩種都有就器材至少留一行。
    static func reminders(tomorrow: [Item], gear: [GearReminder], now: Date, limit: Int = 3)
        -> (shown: [Reminder], hidden: Int) {
        let today = calendar.startOfDay(for: now)
        let gearSlots = gear.isEmpty ? 0 : min(gear.count, max(1, limit - tomorrow.count))
        let dueSlots = min(tomorrow.count, limit - gearSlots)
        var rows: [Reminder] = tomorrow.prefix(dueSlots).map {
            let label = dueLabel($0, now: now, withDay: true)
            let when = $0.kind == .todo && $0.hasTime ? "明天 " + timeText($0.date) : "明天"
            return Reminder(id: "d.\($0.id)", kind: .due, text: $0.title, tag: label.text, date: $0.date, noteID: nil,
                            line: "\(when)：\($0.title)")
        }
        rows += gear.prefix(gearSlots).map { g in
            let shown = g.names.prefix(3).joined(separator: "、")
            let more = g.names.count > 3 ? " 等 \(g.names.count) 件" : ""
            let day = calendar.isDate(g.date, inSameDayAs: today) ? "今天拍" : "明天拍"
            return Reminder(id: "g.\(g.id)", kind: .gear, text: (g.isChecklist ? "清單：" : "器材：") + shown + more,
                            tag: day, date: g.date, noteID: g.id,
                            line: day + "片 · " + (g.isChecklist ? "清單 " : "帶 ") + shown + more)
        }
        return (rows, tomorrow.count + gear.count - rows.count)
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
