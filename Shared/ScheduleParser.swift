import Foundation

/// 日期表的一行：「暫訂12/15拍攝日」→ 12/15、拍攝日、暫訂。
struct ParsedMilestone: Identifiable, Equatable {
    var id = UUID()
    var title: String
    var date: Date
    var hasTime: Bool
    var tentative: Bool
    var icon: String
    var templateID: String?
    var include = true
}

/// 「關鍵字 → 圖示、建議範本」對應表。內建一組，使用者可以自己加（存在 UserDefaults）。
struct ScheduleRule: Codable, Identifiable, Equatable {
    var id = UUID()
    var keyword: String
    var templateID: String?     // nil＝只當待辦
    var icon: String
}

enum ScheduleRules {
    static let key = "lazytodo.scheduleRules"

    static let builtin: [ScheduleRule] = [
        ScheduleRule(keyword: "劇本", templateID: "script", icon: "emoji:memo"),
        ScheduleRule(keyword: "腳本", templateID: "script", icon: "emoji:memo"),
        ScheduleRule(keyword: "機位", templateID: "camera", icon: "emoji:movie_camera"),
        ScheduleRule(keyword: "分鏡", templateID: "storyboard", icon: "emoji:film_frames"),
        ScheduleRule(keyword: "器材", templateID: "list", icon: "emoji:movie_camera"),
        ScheduleRule(keyword: "清單", templateID: "list", icon: "emoji:shopping_bags"),
        ScheduleRule(keyword: "採買", templateID: "list", icon: "emoji:shopping_bags"),
        ScheduleRule(keyword: "提案", templateID: "meeting", icon: "emoji:briefcase"),
        ScheduleRule(keyword: "行前", templateID: "meeting", icon: "emoji:alarm"),
        ScheduleRule(keyword: "會議", templateID: "meeting", icon: "emoji:briefcase"),
        ScheduleRule(keyword: "討論", templateID: "meeting", icon: "emoji:briefcase"),
        ScheduleRule(keyword: "考試", templateID: "exam", icon: "emoji:pencil"),
        ScheduleRule(keyword: "期中", templateID: "exam", icon: "emoji:pencil"),
        ScheduleRule(keyword: "期末", templateID: "exam", icon: "emoji:pencil"),
        ScheduleRule(keyword: "拍攝", templateID: nil, icon: "emoji:clapper"),
        ScheduleRule(keyword: "開拍", templateID: nil, icon: "emoji:clapper"),
        ScheduleRule(keyword: "剪輯", templateID: nil, icon: "emoji:film_frames"),
        ScheduleRule(keyword: "交片", templateID: nil, icon: "emoji:trophy"),
        ScheduleRule(keyword: "繳交", templateID: nil, icon: "emoji:trophy"),
        ScheduleRule(keyword: "截止", templateID: nil, icon: "emoji:trophy"),
    ]

    static var custom: [ScheduleRule] {
        get {
            guard let d = UserDefaults.standard.data(forKey: key),
                  let r = try? JSONDecoder().decode([ScheduleRule].self, from: d) else { return [] }
            return r
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// 使用者自己加的排前面（優先）。
    static var all: [ScheduleRule] { custom + builtin }

    static func match(_ title: String) -> ScheduleRule? {
        all.first { !$0.keyword.isEmpty && title.contains($0.keyword) }
    }
}

enum ScheduleParser {
    private static var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        return c
    }()

    private static let tentativeWords = ["暫訂", "暫定", "待定", "預計", "大概", "可能"]
    private static let datePattern = "(?:\\d{1,2}月\\d{1,2}[日號]?|(?<![\\d/])\\d{1,2}/\\d{1,2}(?![\\d/]))"

    private static func ranges(_ pattern: String, in s: String) -> [NSRange] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).map { $0.range }
    }

    static func parse(_ text: String, now: Date = Date()) -> [ParsedMilestone] {
        // 1. 先用換行、「／」、分號切成一段一段
        let rough = text.components(separatedBy: CharacterSet(charactersIn: "\n／;；"))
        var slices: [String] = []
        for seg in rough {
            let s = seg.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty { continue }
            // 2. 一段裡面有好幾個日期，就在每個日期前面切開
            let rs = ranges(datePattern, in: s)
            if rs.count <= 1 { slices.append(s); continue }
            let ns = s as NSString
            var starts: [Int] = [0]
            for r in rs.dropFirst() {
                var start = r.location
                for w in tentativeWords where start >= w.count {
                    if ns.substring(with: NSRange(location: start - w.count, length: w.count)) == w { start -= w.count; break }
                }
                starts.append(start)
            }
            for (i, st) in starts.enumerated() {
                let end = i + 1 < starts.count ? starts[i + 1] : ns.length
                slices.append(ns.substring(with: NSRange(location: st, length: end - st)))
            }
        }

        var result: [ParsedMilestone] = []
        for s in slices {
            guard let (date, hasTime) = resolveDate(in: s, now: now) else { continue }
            let tentative = tentativeWords.contains { s.contains($0) }
            var title = cleanTitle(s)
            if title.isEmpty { title = "（未命名）" }
            let rule = ScheduleRules.match(title)
            result.append(ParsedMilestone(title: title, date: date, hasTime: hasTime, tentative: tentative,
                                          icon: rule?.icon ?? "emoji:calendar", templateID: rule?.templateID))
        }
        return result.sorted { $0.date < $1.date }
    }

    /// M/D、M月D日 優先（今年；如果已經過了超過 120 天才當作明年）；否則用一般的相對日期（明天、下週三…）。
    private static func resolveDate(in s: String, now: Date) -> (Date, Bool)? {
        let today = cal.startOfDay(for: now)
        var day: Date?
        if let r = ranges(datePattern, in: s).first {
            let m = (s as NSString).substring(with: r)
            let nums = m.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }.compactMap { Int($0) }
            if nums.count >= 2, (1...12).contains(nums[0]), (1...31).contains(nums[1]) {
                var comps = cal.dateComponents([.year], from: today)
                comps.month = nums[0]
                comps.day = nums[1]
                if var d = cal.date(from: comps) {
                    if d < today.addingTimeInterval(-120 * 86400) {
                        comps.year = (comps.year ?? 0) + 1
                        d = cal.date(from: comps) ?? d
                    }
                    day = d
                }
            }
        }
        let parsed = DateParser.parse(s, now: now)   // 取時間（幾點）或相對日期
        if day == nil { day = parsed.map { cal.startOfDay(for: $0.date) } }
        guard let day else { return nil }
        if let p = parsed, p.hasTime {
            let c = cal.dateComponents([.hour, .minute], from: p.date)
            if let t = cal.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: day) { return (t, true) }
        }
        return (day, false)
    }

    private static func cleanTitle(_ s: String) -> String {
        var t = s
        let patterns = [
            datePattern,
            "[（(][一二三四五六日天][）)]",
            "(?:下*)(?:週|周|星期|禮拜)[一二三四五六日天]",
            "大後天|後天|明天|明日|今天|今日",
            "(?:早上|上午|中午|下午|晚上|晚間)?\\s*\\d{1,2}(?:點|時)(?:半|\\d{1,2}分)?",
            "\\d{1,2}:\\d{2}",
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p) else { continue }
            t = re.stringByReplacingMatches(in: t, range: NSRange(location: 0, length: (t as NSString).length), withTemplate: " ")
        }
        for w in tentativeWords { t = t.replacingOccurrences(of: w, with: " ") }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " \t：:-—－、，,。.（）()"))
        return t.components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }
}

// MARK: - 重貼日期表：列出差異

enum DiffKind { case new, changed, removed, same }

struct DiffEntry: Identifiable {
    let id = UUID()
    var kind: DiffKind
    var parsed: ParsedMilestone?
    var existing: Milestone?
    var include: Bool
}

enum ScheduleDiff {
    private static func norm(_ s: String) -> String {
        s.lowercased().components(separatedBy: .whitespaces).joined()
    }

    static func diff(parsed: [ParsedMilestone], existing: [Milestone]) -> [DiffEntry] {
        var used = Set<UUID>()
        var match: [Int: Milestone] = [:]
        // 第一輪：名稱完全一樣的先配對（免得被下面的模糊比對搶走）
        for (i, p) in parsed.enumerated() {
            if let e = existing.first(where: { !used.contains($0.id) && norm($0.title) == norm(p.title) }) {
                used.insert(e.id); match[i] = e
            }
        }
        // 第二輪：名稱互相包含（「拍攝日」和「暫訂拍攝日」）
        for (i, p) in parsed.enumerated() where match[i] == nil {
            let b = norm(p.title)
            if let e = existing.first(where: { e in
                let a = norm(e.title)
                return !used.contains(e.id) && !a.isEmpty && !b.isEmpty && (a.contains(b) || b.contains(a))
            }) { used.insert(e.id); match[i] = e }
        }
        // 第三輪：同一種（都是「劇本」），而且兩邊都只剩一個，才當成同一個
        for (i, p) in parsed.enumerated() where match[i] == nil {
            guard let rb = ScheduleRules.match(p.title) else { continue }
            let olds = existing.filter { !used.contains($0.id) && ScheduleRules.match($0.title)?.keyword == rb.keyword }
            let news = parsed.indices.filter { match[$0] == nil && ScheduleRules.match(parsed[$0].title)?.keyword == rb.keyword }
            if olds.count == 1, news.count == 1, let e = olds.first { used.insert(e.id); match[i] = e }
        }
        var entries: [DiffEntry] = []
        let cal = Calendar.current
        for (i, p) in parsed.enumerated() {
            if let e = match[i] {
                let same = cal.isDate(e.date, equalTo: p.date, toGranularity: p.hasTime || e.hasTime ? .minute : .day)
                    && e.tentative == p.tentative && norm(e.title) == norm(p.title)
                entries.append(DiffEntry(kind: same ? .same : .changed, parsed: p, existing: e, include: !same))
            } else {
                entries.append(DiffEntry(kind: .new, parsed: p, existing: nil, include: true))
            }
        }
        // 舊的有、新的沒有：預設不套用（已打勾的不動）
        for e in existing where !used.contains(e.id) && !e.done {
            entries.append(DiffEntry(kind: .removed, parsed: nil, existing: e, include: false))
        }
        return entries
    }
}
