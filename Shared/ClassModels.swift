import Foundation

/// 課堂模式記下的一個時間點：拍了一張簡報、按了 ★ 重點、打了一句話。
struct ClassMark: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: String          // photo / star / text
    var t: Double             // 錄音第幾秒
    var text: String = ""     // 打的字；照片是文字辨識結果
    var photo: String? = nil  // 照片檔名（PhotoStore）

    init(kind: String, t: Double, text: String = "", photo: String? = nil) {
        self.kind = kind
        self.t = t
        self.text = text
        self.photo = photo
    }
}

/// 時間標籤 [12:34]／[1:02:03]：AI 整理回來的筆記裡，點了跳到錄音那一秒。
enum TimeTag {
    static let pattern = #"\[(\d{1,2}):(\d{2})(?::(\d{2}))?\]"#

    /// 一行裡所有的時間標籤（秒）。
    static func all(in text: String) -> [Double] {
        guard text.contains("[") , let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            func num(_ i: Int) -> Int? {
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : Int(ns.substring(with: r))
            }
            guard let a = num(1), let b = num(2), b < 60 else { return nil }
            if let c = num(3) {
                guard c < 60 else { return nil }
                return Double(a * 3600 + b * 60 + c)
            }
            return Double(a * 60 + b)
        }
    }

    static func first(in text: String) -> Double? { all(in: text).first }

    /// 秒 → 「12:34」或「1:02:03」。
    static func format(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    static func tag(_ seconds: Double) -> String { "[\(format(seconds))]" }
}

/// 課程的上課時段：星期幾＋開始／結束時間（分鐘）。存在 Project.classSlots 的字串「1 09:10-12:00;3 13:10-15:00」。
struct ClassSlot: Codable, Equatable, Hashable, Identifiable {
    var weekday: Int          // 1＝週一 … 7＝週日
    var start: Int            // 從 0:00 起算的分鐘
    var end: Int

    var id: String { "\(weekday)-\(start)-\(end)" }

    static let weekdayNames = ["", "週一", "週二", "週三", "週四", "週五", "週六", "週日"]

    var text: String {
        "\(Self.weekdayNames[min(max(weekday, 1), 7)]) \(Self.hm(start))–\(Self.hm(end))"
    }

    static func hm(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }
}

enum ClassSchedule {
    static func decode(_ s: String) -> [ClassSlot] {
        s.split(separator: ";").compactMap { part in
            let p = part.trimmingCharacters(in: .whitespaces)
            guard let r = p.range(of: #"^(\d)\s+(\d{1,2}):(\d{2})-(\d{1,2}):(\d{2})$"#, options: .regularExpression) else { return nil }
            let nums = p[r].split(whereSeparator: { " :-".contains($0) }).compactMap { Int($0) }
            guard nums.count == 5, (1...7).contains(nums[0]) else { return nil }
            return ClassSlot(weekday: nums[0], start: nums[1] * 60 + nums[2], end: nums[3] * 60 + nums[4])
        }
    }

    static func encode(_ slots: [ClassSlot]) -> String {
        slots.map { "\($0.weekday) \(ClassSlot.hm($0.start))-\(ClassSlot.hm($0.end))" }.joined(separator: ";")
    }

    /// 週一＝1 … 週日＝7。
    static func weekday(_ date: Date, cal: Calendar = .current) -> Int {
        let w = cal.component(.weekday, from: date)   // 週日＝1
        return w == 1 ? 7 : w - 1
    }

    /// 現在是不是這些時段的上課時間（提早 20 分鐘、晚 10 分鐘都算）。
    static func isNow(_ slots: [ClassSlot], now: Date = Date(), cal: Calendar = .current) -> Bool {
        let wd = weekday(now, cal: cal)
        let m = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        return slots.contains { $0.weekday == wd && m >= $0.start - 20 && m <= $0.end + 10 }
    }

    /// 依現在時間挑課程；都不是上課時間就回 nil。
    static func pick(_ courses: [(id: UUID, slots: [ClassSlot])], now: Date = Date(), cal: Calendar = .current) -> UUID? {
        courses.first { isNow($0.slots, now: now, cal: cal) }?.id
    }

    /// 學期第幾週（週次起算日那週＝第 1 週）。
    static func week(termStart: Date?, now: Date = Date(), cal: Calendar = .current) -> Int? {
        guard let s = termStart else { return nil }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: s), to: cal.startOfDay(for: now)).day ?? 0
        guard days >= 0 else { return nil }
        return days / 7 + 1
    }

    /// 筆記標題：「導演分析課 12/9 第 13 週」（沒設週次起算日就用「第 N 堂」）。
    static func noteTitle(course: String, date: Date, week: Int?, lesson: Int, cal: Calendar = .current) -> String {
        let md = "\(cal.component(.month, from: date))/\(cal.component(.day, from: date))"
        let n = week.map { "第 \($0) 週" } ?? "第 \(lesson) 堂"
        return [course, md, n].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 給 Gemini 的檔名：「導演分析課 W13 12-09」（沒週次就不寫 W）。
    static func fileBase(course: String, week: Int?, date: Date, cal: Calendar = .current) -> String {
        let safe = course.replacingOccurrences(of: #"[/\\:?*"<>|《》]"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let md = String(format: "%02d-%02d", cal.component(.month, from: date), cal.component(.day, from: date))
        return [safe.isEmpty ? "課堂" : String(safe.prefix(30)), week.map { "W\($0)" } ?? "", md]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}
