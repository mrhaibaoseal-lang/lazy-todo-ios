import SwiftUI
import SwiftData

/// B6 每週回顧：數字用程式算；本機 AI 只負責一句口語總結（不可用就不顯示那句）。
struct WeeklyStats: Equatable {
    struct Upcoming: Equatable {
        var title: String
        var date: Date
    }
    var weekStart: Date
    var done: Int
    var spent: Int
    var lastWeekSpent: Int
    var upcoming: [Upcoming]
    var staleDrafts: Int

    /// 給模型看的事實（只有數字，不含筆記內容）。
    var facts: String {
        var s = "這週完成 \(done) 件事；花了 \(spent) 元，上週 \(lastWeekSpent) 元。"
        if !upcoming.isEmpty { s += "接下來的期限：" + upcoming.map { "\($0.title)（\(DateText.md($0.date))）" }.joined(separator: "、") + "。" }
        if staleDrafts > 0 { s += "有 \(staleDrafts) 則草稿超過 7 天沒動。" }
        return s
    }
}

enum WeeklyReview {
    static let dismissedKey = "lazytodo.ai.reviewDismissed"
    static let seenKey = "lazytodo.ai.reviewSeen"

    static var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }

    /// 要回顧的那週的週一：週日＝這週；週一＝上週。其他天回 nil（不出現）。
    static func reviewWeek(now: Date = Date()) -> Date? {
        let cal = calendar
        let wd = cal.component(.weekday, from: now) // 1＝週日、2＝週一
        guard let thisWeek = cal.dateInterval(of: .weekOfYear, for: now)?.start else { return nil }
        if wd == 1 { return thisWeek }
        if wd == 2 { return cal.date(byAdding: .day, value: -7, to: thisWeek) }
        return nil
    }

    static func key(_ week: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: week)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    /// 週日都出現（直到收起）；週一只有「週日沒看過」才出現。
    static func shouldShow(now: Date = Date(), defaults: UserDefaults = .standard) -> Date? {
        guard let w = reviewWeek(now: now) else { return nil }
        let k = key(w)
        if defaults.string(forKey: dismissedKey) == k { return nil }
        let isMonday = calendar.component(.weekday, from: now) == 2
        if isMonday, defaults.string(forKey: seenKey) == k, defaults.bool(forKey: seenKey + ".sunday") { return nil }
        return w
    }

    static func markSeen(_ week: Date, now: Date = Date(), defaults: UserDefaults = .standard) {
        defaults.set(key(week), forKey: seenKey)
        defaults.set(calendar.component(.weekday, from: now) == 1, forKey: seenKey + ".sunday")
    }

    static func dismiss(_ week: Date, defaults: UserDefaults = .standard) {
        defaults.set(key(week), forKey: dismissedKey)
    }

    static func compute(week start: Date, todos: [TodoItem], expenses: [Expense], projects: [Project], notes: [Note], now: Date = Date()) -> WeeklyStats {
        let cal = calendar
        let end = cal.date(byAdding: .day, value: 7, to: start) ?? start
        let lastStart = cal.date(byAdding: .day, value: -7, to: start) ?? start
        let done = todos.filter { t in t.isDone && (t.doneAt.map { $0 >= start && $0 < end } ?? false) }.count
        let live = expenses.filter { $0.countsAsSpending }
        let spent = live.filter { $0.date >= start && $0.date < end }.reduce(0) { $0 + $1.amount }
        let last = live.filter { $0.date >= lastStart && $0.date < start }.reduce(0) { $0 + $1.amount }

        let today = cal.startOfDay(for: now)
        var up: [WeeklyStats.Upcoming] = todos.compactMap { t in
            guard !t.isDone, let d = t.dueDate, d >= today else { return nil }
            return .init(title: t.title, date: d)
        }
        for p in projects where !p.finished {
            if let d = p.deadline, d >= today { up.append(.init(title: "\(p.name) \(p.deadlineLabel)", date: d)) }
            for m in p.liveMilestones where !m.done && m.date >= today { up.append(.init(title: m.title, date: m.date)) }
        }
        up.sort { $0.date < $1.date }

        let staleLimit = now.addingTimeInterval(-7 * 86_400)
        let stale = notes.filter { ($0.drawer?.hasRole(.draft) ?? false) && !$0.archived && $0.updatedAt < staleLimit }.count
        return WeeklyStats(weekStart: start, done: done, spent: spent, lastWeekSpent: last, upcoming: Array(up.prefix(3)), staleDrafts: stale)
    }
}

/// 今日頁的回顧卡（Muse 收件卡下面）。
struct WeeklyReviewCard: View {
    @Environment(\.modelContext) private var context
    @Query private var todos: [TodoItem]
    @Query private var expenses: [Expense]
    @Query private var projects: [Project]
    @Query private var notes: [Note]

    @State private var week: Date? = WeeklyReview.shouldShow()
    @State private var line: String?

    var body: some View {
        if AIFeature.weeklyReview.isOn, let w = week {
            let s = WeeklyReview.compute(week: w, todos: todos.filter { !$0.isGone }, expenses: expenses.filter { !$0.isGone },
                                         projects: projects.filter { !$0.isGone }, notes: notes.filter { !$0.isGone })
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("這週回顧", systemImage: "calendar.badge.checkmark")
                        .font(.headline).foregroundStyle(.white)
                    Spacer()
                    Button {
                        WeeklyReview.dismiss(w)
                        withAnimation { week = nil }
                    } label: {
                        Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(Theme.secondary)
                    }
                    .accessibilityLabel("收起回顧，本週不再出現")
                }
                if let line { Text(line).font(.subheadline).foregroundStyle(.orange) }
                HStack(spacing: 10) {
                    stat("\(s.done)", "件完成")
                    stat(MoneyText.amount(s.spent), s.spent > s.lastWeekSpent ? "比上週多 \(MoneyText.amount(s.spent - s.lastWeekSpent))" :
                            (s.spent < s.lastWeekSpent ? "比上週少 \(MoneyText.amount(s.lastWeekSpent - s.spent))" : "和上週一樣"))
                    stat("\(s.staleDrafts)", "則草稿放超過 7 天")
                }
                if !s.upcoming.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("接下來的期限").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary)
                        ForEach(Array(s.upcoming.enumerated()), id: \.offset) { _, u in
                            HStack {
                                Text(DateText.relative(u.date)).font(.caption.weight(.bold)).foregroundStyle(.orange).frame(width: 44, alignment: .leading)
                                Text(u.title).font(.subheadline).foregroundStyle(.white).lineLimit(1)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .cardStyle(tint: .orange)
            .accessibilityIdentifier("today.weeklyReview")
            .task(id: w) {
                WeeklyReview.markSeen(w)
                guard line == nil, let engine = LocalAI.engine(for: .weeklyReview) else { return }
                line = try? await engine.weeklyLine(s.facts)
            }
        }
    }

    private func stat(_ big: String, _ small: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(big).font(.title3.weight(.bold)).foregroundStyle(.white)
            Text(small).font(.caption2).foregroundStyle(Theme.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
