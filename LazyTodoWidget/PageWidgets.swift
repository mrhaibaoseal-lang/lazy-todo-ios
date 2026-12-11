import SwiftUI
import SwiftData
import WidgetKit
import AppIntents

// 小工具第二版：整頁主畫面＝大型「週」＋中型「月」。簡潔、留白多、跟著系統淺色／深色。

// MARK: - 「週」選中哪天（小工具上點日期，存在 App Group，30 分鐘或過午夜後回到今天）

enum WeekSelection {
    private static let dayKey = "lazytodo.widgetWeekDay"
    private static let atKey = "lazytodo.widgetWeekAt"
    static let keep: TimeInterval = 30 * 60

    static func set(offset: Int) {
        guard let ud = SharedStore.defaults else { return }
        let cal = Calendar.current
        let day = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: Date())) ?? Date()
        ud.set(day.timeIntervalSince1970, forKey: dayKey)
        ud.set(Date().timeIntervalSince1970, forKey: atKey)
    }

    /// 目前選中的那天和失效時間；沒選、過期或已經過去的日子就回 nil（＝今天）。
    static func current(now: Date) -> (day: Date, until: Date)? {
        guard let ud = SharedStore.defaults else { return nil }
        let d = ud.double(forKey: dayKey), at = ud.double(forKey: atKey)
        guard d > 0, at > 0 else { return nil }
        let cal = Calendar.current
        let day = Date(timeIntervalSince1970: d)
        let until = min(Date(timeIntervalSince1970: at).addingTimeInterval(keep),
                        cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now)
        guard now < until, day >= cal.startOfDay(for: now) else { return nil }
        return (day, until)
    }
}

struct SelectWeekDayIntent: AppIntent {
    static var title: LocalizedStringResource = "看這天的待辦"
    static var isDiscoverable: Bool = false

    @Parameter(title: "從今天起第幾天") var offset: Int

    init() {}
    init(offset: Int) { self.offset = offset }

    func perform() async throws -> some IntentResult {
        WeekSelection.set(offset: offset)
        return .result()
    }
}

// MARK: - 資料

struct PageEntry: TimelineEntry {
    let date: Date
    let noAppGroup: Bool
    let selected: Date               // 週：卡片顯示哪天
    let strip: [Date]                // 週：今天起 7 天
    let byDay: [Date: [DayAgenda.Item]]
    let monthDays: [Date]
    let monthStart: Date
    let upcoming: [DayAgenda.Item]   // 月：接下來的期限

    var today: Date { Calendar.current.startOfDay(for: date) }
    /// 沒完成的（已完成不顯示）
    func open(_ d: Date) -> [DayAgenda.Item] {
        (byDay[Calendar.current.startOfDay(for: d)] ?? []).filter { !$0.done }
    }
}

enum PageData {
    static func load(at now: Date, selected sel: Date?) -> PageEntry {
        let cal = DayAgenda.calendar
        let today = cal.startOfDay(for: now)
        let strip = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
        let monthDays = DayAgenda.monthGrid(containing: now)
        let monthStart = cal.dateInterval(of: .month, for: now)?.start ?? today
        let selected = sel.map { cal.startOfDay(for: $0) } ?? today
        guard SharedStore.containerURL != nil else {
            return PageEntry(date: now, noAppGroup: true, selected: selected, strip: strip, byDay: [:],
                             monthDays: monthDays, monthStart: monthStart, upcoming: [])
        }
        let ctx = ModelContext(Persistence.shared)
        let from = min(today, monthDays.first ?? today)
        let horizon = cal.date(byAdding: .day, value: 60, to: today) ?? today
        let to = max(horizon, cal.date(byAdding: .day, value: 1, to: monthDays.last ?? today) ?? today)
        let byDay = DayAgenda.items(from: from, to: to, in: ctx)
        let upcoming = byDay.keys.filter { $0 >= today }.sorted()
            .flatMap { k in (byDay[k] ?? []).filter { !$0.done } }
            .prefix(3)
        return PageEntry(date: now, noAppGroup: false, selected: selected, strip: strip, byDay: byDay,
                         monthDays: monthDays, monthStart: monthStart, upcoming: Array(upcoming))
    }

    static func sample() -> PageEntry {
        let cal = DayAgenda.calendar
        let now = Date()
        let today = cal.startOfDay(for: now)
        let strip = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
        func it(_ t: String, _ c: String?, _ d: Date, _ k: DayAgenda.Kind = .todo, _ sub: String? = nil) -> DayAgenda.Item {
            DayAgenda.Item(id: UUID(), kind: k, title: t, colorKey: c, done: false, date: d, hasTime: false, subtitle: sub)
        }
        var byDay: [Date: [DayAgenda.Item]] = [:]
        byDay[today] = [it("交統計報告", nil, today, .todo, "學校"), it("剪預告", "purple", today, .milestone, "短片"), it("買電池", "green", today)]
        if strip.count > 2 { byDay[strip[2]] = [it("拍攝日", "purple", strip[2], .milestone, "短片")] }
        return PageEntry(date: now, noAppGroup: false, selected: today, strip: strip, byDay: byDay,
                         monthDays: DayAgenda.monthGrid(containing: now),
                         monthStart: cal.dateInterval(of: .month, for: now)?.start ?? today,
                         upcoming: byDay.keys.sorted().flatMap { byDay[$0] ?? [] }.prefix(3).map { $0 })
    }
}

struct PageProvider: TimelineProvider {
    func placeholder(in context: Context) -> PageEntry { PageData.sample() }

    func getSnapshot(in context: Context, completion: @escaping (PageEntry) -> Void) {
        completion(context.isPreview ? PageData.sample() : PageData.load(at: Date(), selected: nil))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PageEntry>) -> Void) {
        let now = Date()
        let cal = Calendar.current
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
        var entries: [PageEntry] = []
        if let sel = WeekSelection.current(now: now) {
            entries.append(PageData.load(at: now, selected: sel.day))
            // 選的那天到時間了就回到今天
            if sel.until < midnight { entries.append(PageData.load(at: sel.until, selected: nil)) }
        } else {
            entries.append(PageData.load(at: now, selected: nil))
        }
        entries.append(PageData.load(at: midnight.addingTimeInterval(1), selected: nil))
        completion(Timeline(entries: entries, policy: .after(min(now.addingTimeInterval(30 * 60), midnight.addingTimeInterval(60)))))
    }
}

// MARK: - 共用

private func pageColor(_ it: DayAgenda.Item) -> Color {
    it.colorKey.map { DrawerColor.color(for: $0) } ?? .orange
}

private func pageDayURL(_ d: Date) -> URL {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
    return URL(string: String(format: "lazytodo://calendar/%04d-%02d-%02d", c.year ?? 2000, c.month ?? 1, c.day ?? 1))!
}

private let weekdayShort = ["日", "一", "二", "三", "四", "五", "六"]   // Calendar.weekday 1＝週日

private func weekdayName(_ d: Date) -> String { weekdayShort[Calendar.current.component(.weekday, from: d) - 1] }

// MARK: - 大型「週」

struct WeekCard: View {
    let item: DayAgenda.Item
    var more: Int = 0

    var body: some View {
        if item.kind == .todo {
            Button(intent: ToggleTodoIntent(id: item.id)) { card }.buttonStyle(.plain)
        } else {
            Link(destination: pageDayURL(item.date)) { card }
        }
    }

    private var card: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5).fill(pageColor(item)).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                if let s = detail {
                    Text(s).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if more > 0 {
                Text("+\(more)").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            }
            if item.kind == .todo {
                Image(systemName: "circle").font(.system(size: 17, weight: .light)).foregroundStyle(.tertiary)
            } else {
                Image(systemName: item.kind == .milestone ? "diamond" : "flag")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(pageColor(item))
            }
        }
        .padding(.vertical, 8)
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var detail: String? {
        var parts: [String] = []
        if item.hasTime {
            let f = DateFormatter()
            f.dateFormat = "HH:mm"
            parts.append(f.string(from: item.date))
        }
        if let s = item.subtitle, !s.isEmpty { parts.append(s) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct WeekFocusView: View {
    let entry: PageEntry

    var body: some View {
        let cal = Calendar.current
        let items = entry.open(entry.selected)
        let shown = Array(items.prefix(3))
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: -2) {
                    Text(cal.isDate(entry.selected, inSameDayAs: entry.today) ? "今天 · 週\(weekdayName(entry.selected))"
                         : "\(cal.component(.month, from: entry.selected)) 月 · 週\(weekdayName(entry.selected))")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    Text("\(cal.component(.day, from: entry.selected))")
                        .font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(.primary)
                }
                Spacer()
                Text(items.isEmpty ? "沒有待辦" : "還有 \(items.count) 件")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
            Spacer(minLength: 10)
            if shown.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.circle").font(.system(size: 26, weight: .light)).foregroundStyle(.tertiary)
                    Text("這天沒有要做的事").font(.system(size: 13)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 166)
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, it in
                        WeekCard(item: it, more: i == shown.count - 1 ? items.count - shown.count : 0)
                    }
                }
                .frame(minHeight: 166, alignment: .top)
            }
            Spacer(minLength: 10)
            HStack(spacing: 4) {
                ForEach(Array(entry.strip.enumerated()), id: \.offset) { i, d in
                    dayButton(d, offset: i)
                }
            }
        }
    }

    private func dayButton(_ d: Date, offset: Int) -> some View {
        let cal = Calendar.current
        let sel = cal.isDate(d, inSameDayAs: entry.selected)
        let dots = Array(entry.open(d).prefix(3))
        return Button(intent: SelectWeekDayIntent(offset: offset)) {
            VStack(spacing: 3) {
                Text(offset == 0 ? "今" : weekdayName(d)).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(sel ? AnyShapeStyle(Color(uiColor: .systemBackground).opacity(0.75)) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                Text("\(cal.component(.day, from: d))").font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(sel ? AnyShapeStyle(Color(uiColor: .systemBackground)) : AnyShapeStyle(HierarchicalShapeStyle.primary))
                HStack(spacing: 2) {
                    ForEach(dots) { Circle().fill(pageColor($0)).frame(width: 4, height: 4) }
                }
                .frame(height: 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(sel ? Color.primary : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 中型「月」

struct MonthDeadlineView: View {
    let entry: PageEntry

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            monthGrid.frame(width: 150)
            VStack(alignment: .leading, spacing: 7) {
                Text("接下來").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                if entry.upcoming.isEmpty {
                    Text("最近沒有期限").font(.system(size: 13)).foregroundStyle(.secondary)
                }
                ForEach(entry.upcoming) { it in
                    Link(destination: pageDayURL(it.date)) {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 1.5).fill(pageColor(it)).frame(width: 3, height: 30)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(it.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                                Text(when(it.date)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func when(_ d: Date) -> String {
        let cal = Calendar.current
        let n = cal.dateComponents([.day], from: entry.today, to: cal.startOfDay(for: d)).day ?? 0
        switch n {
        case 0: return "今天"
        case 1: return "明天"
        default: return "\(cal.component(.month, from: d))/\(cal.component(.day, from: d)) · \(n) 天後"
        }
    }

    private var monthGrid: some View {
        let cal = DayAgenda.calendar
        let rows = stride(from: 0, to: entry.monthDays.count, by: 7).map {
            Array(entry.monthDays[$0..<min($0 + 7, entry.monthDays.count)])
        }
        let rowH: CGFloat = rows.count > 5 ? 17 : 19.5
        return VStack(spacing: 0) {
            Text("\(cal.component(.month, from: entry.monthStart)) 月")
                .font(.system(size: 13, weight: .bold)).foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 3)
            HStack(spacing: 0) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) {
                    Text($0).font(.system(size: 8.5, weight: .semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 2)
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 0) {
                    ForEach(rows[r], id: \.self) { d in
                        cell(d, height: rowH)
                    }
                }
            }
        }
    }

    @ViewBuilder private func cell(_ d: Date, height: CGFloat) -> some View {
        let cal = DayAgenda.calendar
        let inMonth = cal.isDate(d, equalTo: entry.monthStart, toGranularity: .month)
        let isToday = cal.isDate(d, inSameDayAs: entry.today)
        let past = d < entry.today
        let dots = inMonth ? Array(entry.open(d).prefix(2)) : []
        let content = VStack(spacing: 1) {
            Text(inMonth ? "\(cal.component(.day, from: d))" : "")
                .font(.system(size: 10, weight: isToday ? .bold : .medium))
                .foregroundStyle(isToday ? AnyShapeStyle(Color(uiColor: .systemBackground))
                                 : (past ? AnyShapeStyle(HierarchicalShapeStyle.tertiary) : AnyShapeStyle(HierarchicalShapeStyle.primary)))
                .frame(width: 15, height: 15)
                .background(isToday ? Color.primary : Color.clear, in: Circle())
            HStack(spacing: 2) {
                ForEach(dots) { Circle().fill(pageColor($0)).frame(width: 3, height: 3) }
            }
            .frame(height: 3)
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)

        if inMonth {
            Link(destination: pageDayURL(d)) { content }
        } else {
            content
        }
    }
}

// MARK: - Widget 定義

struct PageWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PageEntry

    var body: some View {
        Group {
            if entry.noAppGroup {
                Text("讀不到 App 資料").font(.caption).foregroundStyle(.red)
            } else if family == .systemLarge {
                WeekFocusView(entry: entry)
            } else {
                MonthDeadlineView(entry: entry)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(for: .widget) { Color(uiColor: .systemBackground) }
    }
}

struct WeekFocusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WeekFocusWidget", provider: PageProvider()) { PageWidgetView(entry: $0) }
            .configurationDisplayName("週")
            .description("大大的日期和那天要做的事；點下面的日期看別天，點卡片直接完成。")
            .supportedFamilies([.systemLarge])
    }
}

struct MonthDeadlineWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MonthDeadlineWidget", provider: PageProvider()) { PageWidgetView(entry: $0) }
            .configurationDisplayName("月")
            .description("本月月曆和接下來的期限。")
            .supportedFamilies([.systemMedium])
    }
}
