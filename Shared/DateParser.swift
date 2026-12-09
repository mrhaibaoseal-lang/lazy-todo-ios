import Foundation

/// 從中文句子裡抓日期，例如「週五前交統計報告」「下週三下午3點開會」「12/25 聖誕節」。
struct ParsedDate {
    var date: Date
    var hasTime: Bool
}

enum DateParser {
    private static var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2 // 週一開頭
        c.locale = Locale(identifier: "zh_Hant_TW")
        return c
    }()

    private static func match(_ pattern: String, in s: String) -> [String?]? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
    }

    /// requireDay：一定要有「哪一天」才算（長文字、截圖辨識用，避免狀態列的「4:26」、劇本裡的「明天」被當成待辦）。
    static func parse(_ text: String, now: Date = Date(), requireDay: Bool = false) -> ParsedDate? {
        let cal = calendar
        let today = cal.startOfDay(for: now)
        var day: Date?

        // 1. 今天／明天／後天
        if text.contains("大後天") { day = cal.date(byAdding: .day, value: 3, to: today) }
        else if text.contains("後天") { day = cal.date(byAdding: .day, value: 2, to: today) }
        else if text.contains("明天") || text.contains("明日") { day = cal.date(byAdding: .day, value: 1, to: today) }
        else if text.contains("今天") || text.contains("今日") || text.contains("今晚") { day = today }

        // 2. N 天後
        if day == nil, let m = match("(\\d{1,3})\\s*天後", in: text), let n = m[1].flatMap({ Int($0) }) {
            day = cal.date(byAdding: .day, value: n, to: today)
        }

        // 3. (下)週X
        if day == nil, let m = match("(下*)(?:週|周|星期|禮拜)([一二三四五六日天])", in: text) {
            let nextCount = (m[1] ?? "").count
            let idxMap: [String: Int] = ["一": 0, "二": 1, "三": 2, "四": 3, "五": 4, "六": 5, "日": 6, "天": 6]
            if let ch = m[2], let idx = idxMap[ch],
               let weekStart = cal.dateInterval(of: .weekOfYear, for: today)?.start,
               var target = cal.date(byAdding: .day, value: nextCount * 7 + idx, to: weekStart) {
                if nextCount == 0 && target < today {
                    target = cal.date(byAdding: .day, value: 7, to: target) ?? target
                }
                day = target
            }
        }

        // 4. M月D日 或 M/D
        if day == nil {
            let m = match("(\\d{1,2})月(\\d{1,2})[日號]?", in: text)
                ?? match("(?<![\\d/])(\\d{1,2})/(\\d{1,2})(?![\\d/])", in: text)
            if let m, let mo = m[1].flatMap({ Int($0) }), let d = m[2].flatMap({ Int($0) }),
               (1...12).contains(mo), (1...31).contains(d) {
                var comps = cal.dateComponents([.year], from: today)
                comps.month = mo
                comps.day = d
                if var date = cal.date(from: comps) {
                    // 已經過了兩個月以上才當作明年（「12/8 劇本」在 12/10 寫，是這個月的事，不是明年）
                    if let limit = cal.date(byAdding: .day, value: -60, to: today), date < limit {
                        comps.year = (comps.year ?? 0) + 1
                        date = cal.date(from: comps) ?? date
                    }
                    day = date
                }
            }
        }

        // 5. 時間：下午3點、晚上8:30、14:00
        var hour: Int?
        var minute = 0
        if let m = match("(早上|上午|中午|下午|晚上|晚間)\\s*(\\d{1,2})(?:點|:(\\d{2})|時)(半)?", in: text),
           let h = m[2].flatMap({ Int($0) }) {
            hour = adjust(h, period: m[1] ?? "")
            minute = m[3].flatMap { Int($0) } ?? (m[4] != nil ? 30 : 0)
        } else if let m = match("(?<!\\d)(\\d{1,2}):(\\d{2})(?!\\d)", in: text),
                  let h = m[1].flatMap({ Int($0) }), let mi = m[2].flatMap({ Int($0) }), h < 24, mi < 60 {
            hour = h
            minute = mi
        }

        if day == nil, requireDay { return nil }
        if day == nil, let h = hour { // 只有時間：今天，過了就明天
            let t = cal.date(bySettingHour: h, minute: minute, second: 0, of: today) ?? today
            return ParsedDate(date: t < now ? (cal.date(byAdding: .day, value: 1, to: t) ?? t) : t, hasTime: true)
        }
        guard let day else { return nil }
        if let h = hour, let t = cal.date(bySettingHour: h, minute: minute, second: 0, of: day) {
            return ParsedDate(date: t, hasTime: true)
        }
        return ParsedDate(date: day, hasTime: false)
    }

    /// 只抓時間（給重複待辦用）：下午3點、晚上8:30、14:00，另外接受單獨的「9點」。
    static func parseTime(_ text: String) -> (hour: Int, minute: Int)? {
        if let m = match("(早上|上午|中午|下午|晚上|晚間)\\s*(\\d{1,2})(?:點|:(\\d{2})|時)(半)?", in: text),
           let h = m[2].flatMap({ Int($0) }) {
            return (adjust(h, period: m[1] ?? ""), m[3].flatMap { Int($0) } ?? (m[4] != nil ? 30 : 0))
        }
        if let m = match("(?<!\\d)(\\d{1,2}):(\\d{2})(?!\\d)", in: text),
           let h = m[1].flatMap({ Int($0) }), let mi = m[2].flatMap({ Int($0) }), h < 24, mi < 60 {
            return (h, mi)
        }
        if let m = match("(?<!\\d)(\\d{1,2})\\s*[點時](半)?", in: text), let h = m[1].flatMap({ Int($0) }), h < 24 {
            return (h, m[2] != nil ? 30 : 0)
        }
        return nil
    }

    private static func adjust(_ h: Int, period: String) -> Int {
        switch period {
        case "下午", "晚上", "晚間": return h < 12 ? h + 12 : h
        case "中午": return h < 11 ? h + 12 : h
        default: return h
        }
    }
}
