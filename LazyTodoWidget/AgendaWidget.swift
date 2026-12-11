import SwiftUI
import SwiftData
import WidgetKit
import AppIntents

// MARK: - 本週＋本月（大：本週在上、本月在下；中：本週七欄；小：本月月曆）

struct AgendaEntry: TimelineEntry {
    let date: Date
    let noAppGroup: Bool
    let week: [Date]
    let monthDays: [Date]
    let monthStart: Date
    let byDay: [Date: [DayAgenda.Item]]
    let overdue: Int

    var today: Date { DayAgenda.calendar.startOfDay(for: date) }
    func items(_ d: Date) -> [DayAgenda.Item] { byDay[DayAgenda.calendar.startOfDay(for: d)] ?? [] }
    var todayLeft: Int { items(today).filter { !$0.done }.count }
    var weekDone: Int { week.flatMap { items($0) }.filter { $0.done }.count }
    var weekTotal: Int { week.flatMap { items($0) }.filter { $0.kind != .deadline }.count }
}

enum AgendaData {
    static func load(at now: Date) -> AgendaEntry {
        let cal = DayAgenda.calendar
        let week = DayAgenda.week(containing: now)
        let monthDays = DayAgenda.monthGrid(containing: now)
        let monthStart = cal.dateInterval(of: .month, for: now)?.start ?? now
        guard SharedStore.containerURL != nil else {
            return AgendaEntry(date: now, noAppGroup: true, week: week, monthDays: monthDays,
                               monthStart: monthStart, byDay: [:], overdue: 0)
        }
        let ctx = ModelContext(Persistence.shared)
        let from = min(week.first ?? now, monthDays.first ?? now)
        let lastDay = max(week.last ?? now, monthDays.last ?? now)
        let to = cal.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
        return AgendaEntry(date: now, noAppGroup: false, week: week, monthDays: monthDays, monthStart: monthStart,
                           byDay: DayAgenda.items(from: from, to: to, in: ctx),
                           overdue: DayAgenda.overdueCount(before: cal.startOfDay(for: now), in: ctx))
    }

    static func sample() -> AgendaEntry {
        let cal = DayAgenda.calendar
        let now = Date()
        let week = DayAgenda.week(containing: now)
        var byDay: [Date: [DayAgenda.Item]] = [:]
        let titles = [["交報告"], ["剪預告", "買電池"], [], ["勘景"], ["拍攝日"], ["家聚"], []]
        for (i, d) in week.enumerated() {
            byDay[cal.startOfDay(for: d)] = titles[i].map {
                DayAgenda.Item(id: UUID(), kind: .todo, title: $0, colorKey: nil, done: false, date: d, hasTime: false)
            }
        }
        return AgendaEntry(date: now, noAppGroup: false, week: week, monthDays: DayAgenda.monthGrid(containing: now),
                           monthStart: cal.dateInterval(of: .month, for: now)?.start ?? now, byDay: byDay, overdue: 0)
    }
}

struct AgendaProvider: TimelineProvider {
    func placeholder(in context: Context) -> AgendaEntry { AgendaData.sample() }

    func getSnapshot(in context: Context, completion: @escaping (AgendaEntry) -> Void) {
        completion(context.isPreview ? AgendaData.sample() : AgendaData.load(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AgendaEntry>) -> Void) {
        let now = Date()
        let cal = DayAgenda.calendar
        // 現在一筆、午夜一筆（過了 12 點馬上換成新的一天），之後每 30 分鐘再讀一次
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
        let entries = [AgendaData.load(at: now), AgendaData.load(at: midnight.addingTimeInterval(1))]
        let next = min(now.addingTimeInterval(30 * 60), midnight.addingTimeInterval(60))
        completion(Timeline(entries: entries, policy: .after(next)))
    }
}

/// 小工具上的打勾按鈕（iOS 17 互動小工具）。
struct ToggleTodoIntent: AppIntent {
    static var title: LocalizedStringResource = "完成待辦"
    static var isDiscoverable: Bool = false

    @Parameter(title: "待辦 ID") var todoID: String

    init() {}
    init(id: UUID) { todoID = id.uuidString }

    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: todoID) { await WidgetToggles.toggle(id) }
        return .result()
    }
}

// MARK: - 共用小元件

private let agendaBG = Color(red: 0.06, green: 0.06, blue: 0.07)
private let weekdayNames = ["一", "二", "三", "四", "五", "六", "日"]

private func dayURL(_ d: Date) -> URL {
    let c = DayAgenda.calendar.dateComponents([.year, .month, .day], from: d)
    return URL(string: String(format: "lazytodo://calendar/%04d-%02d-%02d", c.year ?? 2000, c.month ?? 1, c.day ?? 1))!
}

private func itemColor(_ it: DayAgenda.Item) -> Color {
    it.colorKey.map { DrawerColor.color(for: $0) } ?? .orange
}

/// 一件事：待辦＝圓圈（可點勾）、里程碑＝菱形、期限＝旗子。
struct AgendaChip: View {
    let item: DayAgenda.Item
    var font: Font = .system(size: 12)

    var body: some View {
        if item.kind == .todo {
            Button(intent: ToggleTodoIntent(id: item.id)) { label }
                .buttonStyle(.plain)
        } else {
            label
        }
    }

    private var label: some View {
        HStack(spacing: 3) {
            mark
            Text(item.title)
                .font(font)
                .strikethrough(item.done)
                .foregroundStyle(.white.opacity(item.done ? 0.4 : 0.95))
                .lineLimit(1)
        }
    }

    @ViewBuilder private var mark: some View {
        let c = itemColor(item)
        switch item.kind {
        case .todo:
            Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(c)
        case .milestone:
            Image(systemName: item.done ? "diamond.fill" : "diamond")
                .font(.system(size: 9, weight: .bold)).foregroundStyle(c)
        case .deadline:
            Image(systemName: "flag.fill").font(.system(size: 9)).foregroundStyle(c)
        }
    }
}

/// 本月月曆（每格日期＋最多 3 個小點；今天橘圈；可選擇把本週那排加底色）。
struct MonthGrid: View {
    let entry: AgendaEntry
    var rowHeight: CGFloat = 17
    var highlightWeek = true
    var linkDays = true

    var body: some View {
        let cal = DayAgenda.calendar
        let rows = stride(from: 0, to: entry.monthDays.count, by: 7).map { Array(entry.monthDays[$0..<min($0 + 7, entry.monthDays.count)]) }
        VStack(spacing: 1) {
            HStack(spacing: 0) {
                ForEach(weekdayNames, id: \.self) {
                    Text($0).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.35)).frame(maxWidth: .infinity)
                }
            }
            ForEach(rows.indices, id: \.self) { r in
                let isThisWeek = highlightWeek && rows[r].contains { cal.isDate($0, inSameDayAs: entry.today) }
                HStack(spacing: 0) {
                    ForEach(rows[r], id: \.self) { d in cell(d) }
                }
                .frame(height: rowHeight)
                .background(isThisWeek ? Color.white.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 5))
            }
        }
    }

    @ViewBuilder private func cell(_ d: Date) -> some View {
        let cal = DayAgenda.calendar
        let inMonth = cal.isDate(d, equalTo: entry.monthStart, toGranularity: .month)
        let isToday = cal.isDate(d, inSameDayAs: entry.today)
        let past = d < entry.today
        let dots = inMonth ? Array(entry.items(d).filter { !$0.done }.prefix(3)) : []
        let content = ZStack {
            if isToday {
                Circle().stroke(Color.orange, lineWidth: 1.5).frame(width: rowHeight + 1, height: rowHeight + 1)
            }
            Text("\(cal.component(.day, from: d))")
                .font(.system(size: 10.5, weight: isToday ? .bold : .regular))
                .foregroundStyle(.white.opacity(!inMonth ? 0.2 : (past && !isToday ? 0.4 : 0.9)))
                .offset(y: dots.isEmpty ? 0 : -2)
            if !dots.isEmpty {
                HStack(spacing: 2) {
                    ForEach(dots) { Circle().fill(itemColor($0)).frame(width: 3, height: 3) }
                }
                .offset(y: rowHeight / 2 - 2.5)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)

        if linkDays && inMonth {
            Link(destination: dayURL(d)) { content }
        } else {
            content
        }
    }
}

// MARK: - 大型：本週（上）＋本月（下）

struct WeekRow: View {
    let entry: AgendaEntry
    let day: Date
    let index: Int

    var body: some View {
        let cal = DayAgenda.calendar
        let isToday = cal.isDate(day, inSameDayAs: entry.today)
        let all = entry.items(day)
        let shown = Array(all.prefix(2))
        HStack(spacing: 6) {
            Link(destination: dayURL(day)) {
                Text("\(weekdayNames[index]) \(cal.component(.day, from: day))")
                    .font(.system(size: 11, weight: isToday ? .bold : .medium))
                    .foregroundStyle(isToday ? Color.orange : .white.opacity(0.6))
                    .frame(width: 36, alignment: .leading)
            }
            if shown.isEmpty {
                Text("—").font(.system(size: 11)).foregroundStyle(.white.opacity(0.25))
            }
            ForEach(shown) { AgendaChip(item: $0) }
            if all.count > shown.count {
                Link(destination: dayURL(day)) {
                    Text("+\(all.count - shown.count)").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(height: 22)
        .background(isToday ? Color(red: 0.39, green: 0.4, blue: 0.95).opacity(0.25) : .clear,
                    in: RoundedRectangle(cornerRadius: 6))
        .opacity(day < entry.today && !isToday ? 0.5 : 1)
    }
}

struct AgendaLargeView: View {
    let entry: AgendaEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text("本週").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                Spacer()
                Text(summary).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            }
            VStack(spacing: 2) {
                ForEach(Array(entry.week.enumerated()), id: \.offset) { i, d in
                    WeekRow(entry: entry, day: d, index: i)
                }
            }
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.vertical, 1)
            HStack {
                Text("\(DayAgenda.calendar.component(.month, from: entry.monthStart)) 月")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                Spacer()
            }
            MonthGrid(entry: entry, rowHeight: entry.monthDays.count > 35 ? 15 : 17)
            Spacer(minLength: 0)
        }
    }

    private var summary: String {
        var s = "今天剩 \(entry.todayLeft) 件"
        if entry.overdue > 0 { s += " · 逾期 \(entry.overdue)" }
        return s
    }
}

// MARK: - 中型：本週七欄

struct AgendaMediumView: View {
    let entry: AgendaEntry

    var body: some View {
        let cal = DayAgenda.calendar
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text("本週").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                Spacer()
                Text("今天剩 \(entry.todayLeft) 件").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            }
            HStack(spacing: 3) {
                ForEach(Array(entry.week.enumerated()), id: \.offset) { i, d in
                    let isToday = cal.isDate(d, inSameDayAs: entry.today)
                    let all = entry.items(d)
                    VStack(alignment: .leading, spacing: 2) {
                        Link(destination: dayURL(d)) {
                            VStack(spacing: 0) {
                                Text(weekdayNames[i]).font(.system(size: 9, weight: .semibold))
                                Text("\(cal.component(.day, from: d))").font(.system(size: 12, weight: .bold))
                            }
                            .foregroundStyle(isToday ? Color.orange : .white.opacity(0.75))
                            .frame(maxWidth: .infinity)
                        }
                        ForEach(all.prefix(3)) { AgendaChip(item: $0, font: .system(size: 10)) }
                        if all.count > 3 {
                            Text("+\(all.count - 3)").font(.system(size: 9)).foregroundStyle(.white.opacity(0.5))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(isToday ? Color(red: 0.39, green: 0.4, blue: 0.95).opacity(0.28) : Color.white.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        if isToday { RoundedRectangle(cornerRadius: 7).stroke(Color.orange, lineWidth: 1) }
                    }
                    .opacity(d < entry.today && !isToday ? 0.5 : 1)
                }
            }
        }
    }
}

// MARK: - 小型：本月月曆

struct AgendaSmallView: View {
    let entry: AgendaEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(DayAgenda.calendar.component(.month, from: entry.monthStart)) 月")
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                Spacer()
                Text("今天 \(entry.todayLeft) 件").font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            }
            MonthGrid(entry: entry, rowHeight: entry.monthDays.count > 35 ? 15.5 : 18.5, highlightWeek: false, linkDays: false)
            Spacer(minLength: 0)
        }
        .widgetURL(dayURL(entry.today))
    }
}

struct AgendaWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: AgendaEntry

    var body: some View {
        Group {
            if entry.noAppGroup {
                Text("讀不到 App 資料").font(.caption).foregroundStyle(.red)
            } else {
                switch family {
                case .systemLarge: AgendaLargeView(entry: entry)
                case .systemMedium: AgendaMediumView(entry: entry)
                default: AgendaSmallView(entry: entry)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(agendaBG, for: .widget)
    }
}

struct AgendaWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "AgendaWidget", provider: AgendaProvider()) { AgendaWidgetView(entry: $0) }
            .configurationDisplayName("本週＋本月")
            .description("大：本週七天＋本月月曆，圓圈點了直接完成。中：本週七欄。小：本月月曆。")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
