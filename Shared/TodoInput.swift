import Foundation
import SwiftData

/// 聰明輸入：「每週一 9點交週報 #學校 !」→ 重複＋時間＋清單＋重要。
enum TodoInput {
    struct Result {
        var title: String
        var date: Date?
        var hasTime: Bool
        var rule: RepeatRule
        var listName: String?
        var flagged: Bool
    }

    private static func match(_ pattern: String, in s: String) -> [String?]? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
    }

    /// 只抓重複規則（沒有就是 none）。monthlyDay 是「每月 5 號」的 5。
    static func repeatRule(in text: String) -> (rule: RepeatRule, monthlyDay: Int?) {
        if let m = match("每(?:週|周|星期|禮拜)([一二三四五六日天]{1,7})", in: text), let chars = m[1] {
            let idx: [Character: Int] = ["一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "日": 7, "天": 7]
            let days = Array(Set(chars.compactMap { idx[$0] }))
            if !days.isEmpty { return (RepeatRule(kind: .weekly, weekdays: days), nil) }
        }
        if text.contains("平日") || text.contains("每個工作日") {
            return (RepeatRule(kind: .weekly, weekdays: [1, 2, 3, 4, 5]), nil)
        }
        if text.contains("每天") || text.contains("每日") { return (RepeatRule(kind: .daily), nil) }
        if let m = match("每月\\s*(\\d{1,2})\\s*[號日]?", in: text), let d = m[1].flatMap({ Int($0) }), (1...31).contains(d) {
            return (RepeatRule(kind: .monthly), d)
        }
        if text.contains("每月") { return (RepeatRule(kind: .monthly), nil) }
        if text.contains("每年") { return (RepeatRule(kind: .yearly), nil) }
        return (RepeatRule(), nil)
    }

    /// 解析一行待辦。沒有日期也沒有重複時 date 是 nil。
    static func parse(_ raw: String, now: Date = Date()) -> Result {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var flagged = false
        while text.hasSuffix("!") || text.hasSuffix("！") {
            flagged = true
            text = String(text.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        var listName: String?
        if let m = match("(?:^|\\s)[#＃]([^\\s#＃!！]+)", in: text), let name = m[1] {
            listName = name
            text = text.replacingOccurrences(of: "#" + name, with: "")
                .replacingOccurrences(of: "＃" + name, with: "")
                .trimmingCharacters(in: .whitespaces)
        }

        let (rule, monthlyDay) = repeatRule(in: text)
        let cal = Calendar.current
        let parsed = DateParser.parse(text, now: now)
        var date = parsed?.date
        var hasTime = parsed?.hasTime ?? false

        if rule.isRepeating {
            let time = DateParser.parseTime(text)
            hasTime = time != nil
            switch rule.kind {
            case .monthly:
                var comps = cal.dateComponents([.year, .month], from: now)
                comps.day = monthlyDay ?? cal.component(.day, from: now)
                var d = cal.date(from: comps) ?? now
                if let t = time { d = cal.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: d) ?? d }
                if d < cal.startOfDay(for: now) || (time != nil && d < now) { d = cal.date(byAdding: .month, value: 1, to: d) ?? d }
                date = d
            case .yearly:
                if date == nil { date = cal.startOfDay(for: now) }
            default:
                date = rule.firstOccurrence(from: now, hour: time?.hour, minute: time?.minute ?? 0)
            }
        }

        return Result(title: text.isEmpty ? raw : text, date: date, hasTime: hasTime, rule: rule, listName: listName, flagged: flagged)
    }

    /// 建立待辦（不一定要有日期：待辦頁的輸入條用）。
    @MainActor
    @discardableResult
    static func makeTodo(from raw: String, requireDate: Bool = false, in context: ModelContext, defaultList: TodoList? = nil) -> TodoItem? {
        let r = parse(raw)
        if requireDate && r.date == nil { return nil }
        guard !r.title.isEmpty else { return nil }
        let todo = TodoItem(title: String(r.title.prefix(80)), dueDate: r.date, hasTime: r.hasTime)
        todo.isFlagged = r.flagged
        todo.rule = r.rule
        let lists = (try? context.fetch(FetchDescriptor<TodoList>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        if let n = r.listName {
            todo.list = lists.first { $0.name == n } ?? lists.first { $0.name.contains(n) || n.contains($0.name) }
        }
        if todo.list == nil { todo.list = defaultList }
        context.insert(todo)
        return todo
    }
}
