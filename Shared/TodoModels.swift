import Foundation
import SwiftData

/// 待辦清單（學校、拍片、生活、要買…），使用者可自己新增。
@Model
final class TodoList {
    var id: UUID = UUID()
    var name: String = ""
    var colorKey: String = "blue"      // 對應 DrawerColor
    var icon: String = "emoji:bookmark_tabs"
    var sortIndex: Int = 0
    var createdAt: Date = Date()

    @Relationship(deleteRule: .nullify, inverse: \TodoItem.list)
    var todos: [TodoItem] = []

    init(name: String, colorKey: String = "blue", icon: String = "emoji:bookmark_tabs", sortIndex: Int = 0) {
        self.name = name
        self.colorKey = colorKey
        self.icon = icon
        self.sortIndex = sortIndex
    }
}

struct TodoSubtask: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var title: String
    var done: Bool = false
}

extension TodoItem {
    var subtasks: [TodoSubtask] {
        get {
            guard let d = subtasksData else { return [] }
            return (try? JSONDecoder().decode([TodoSubtask].self, from: d)) ?? []
        }
        set {
            subtasksData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue)
        }
    }

    var rule: RepeatRule {
        get { RepeatRule(raw: repeatRule) }
        set { repeatRule = newValue.raw }
    }
}

/// 重複規則。weekly 的數字：1＝週一 … 7＝週日。
struct RepeatRule: Equatable {
    enum Kind: String { case none, daily, weekly, monthly, yearly }
    var kind: Kind = .none
    var weekdays: [Int] = []

    init(kind: Kind = .none, weekdays: [Int] = []) {
        self.kind = kind
        self.weekdays = weekdays.sorted()
    }

    init(raw: String) {
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        kind = Kind(rawValue: parts.first ?? "none") ?? .none
        if kind == .weekly, parts.count > 1 {
            weekdays = parts[1].split(separator: ",").compactMap { Int($0) }.filter { (1...7).contains($0) }.sorted()
        }
        if kind == .weekly && weekdays.isEmpty { kind = .none }
    }

    var raw: String {
        switch kind {
        case .weekly: return "weekly:" + weekdays.map(String.init).joined(separator: ",")
        default: return kind.rawValue
        }
    }

    var isRepeating: Bool { kind != .none }

    var label: String {
        switch kind {
        case .none: return "不重複"
        case .daily: return "每天"
        case .monthly: return "每月"
        case .yearly: return "每年"
        case .weekly:
            if weekdays == [1, 2, 3, 4, 5] { return "平日" }
            if weekdays.count == 7 { return "每天" }
            let names = ["", "一", "二", "三", "四", "五", "六", "日"]
            return "每週" + weekdays.map { names[$0] }.joined()
        }
    }

    /// 1＝週一 … 7＝週日
    private static func mondayFirstWeekday(_ d: Date, _ cal: Calendar) -> Int {
        let w = cal.component(.weekday, from: d) // 1＝週日
        return w == 1 ? 7 : w - 1
    }

    /// 嚴格晚於 date 的下一次（保留時分）。
    func next(after date: Date, calendar cal: Calendar = .current) -> Date? {
        switch kind {
        case .none: return nil
        case .daily: return cal.date(byAdding: .day, value: 1, to: date)
        case .monthly: return cal.date(byAdding: .month, value: 1, to: date)
        case .yearly: return cal.date(byAdding: .year, value: 1, to: date)
        case .weekly:
            for i in 1...7 {
                if let d = cal.date(byAdding: .day, value: i, to: date),
                   weekdays.contains(Self.mondayFirstWeekday(d, cal)) { return d }
            }
            return nil
        }
    }

    /// 從今天起（含今天）第一個符合的日子；time 是要套上的時分。
    func firstOccurrence(from now: Date, hour: Int?, minute: Int, calendar cal: Calendar = .current) -> Date {
        let today = cal.startOfDay(for: now)
        var day = today
        if kind == .weekly {
            for i in 0...7 {
                if let d = cal.date(byAdding: .day, value: i, to: today),
                   weekdays.contains(Self.mondayFirstWeekday(d, cal)) { day = d; break }
            }
        }
        if let h = hour {
            let t = cal.date(bySettingHour: h, minute: minute, second: 0, of: day) ?? day
            // 今天的時間已經過了就換下一次
            if t < now, let n = next(after: t, calendar: cal) { return n }
            return t
        }
        return day
    }
}
