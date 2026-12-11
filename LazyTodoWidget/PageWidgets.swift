import SwiftUI
import SwiftData
import WidgetKit
import AppIntents

// 小工具第三版：大型「週」＝深色一眼版面（今天要做／別忘了／一週）；中型「月」＝月曆＋接下來（跟系統淺色／深色）。

// MARK: - 資料

struct PageEntry: TimelineEntry {
    let date: Date
    let noAppGroup: Bool
    let strip: [Date]                // 週：今天起 7 天
    let reminders: [DayAgenda.Reminder]   // 週：別忘了（明天截止的事＋要帶的器材）
    let hiddenReminders: Int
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
    static func load(at now: Date) -> PageEntry {
        let cal = DayAgenda.calendar
        let today = cal.startOfDay(for: now)
        let strip = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
        let monthDays = DayAgenda.monthGrid(containing: now)
        let monthStart = cal.dateInterval(of: .month, for: now)?.start ?? today
        guard SharedStore.containerURL != nil else {
            return PageEntry(date: now, noAppGroup: true, strip: strip, reminders: [], hiddenReminders: 0, byDay: [:],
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
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today) ?? today
        let r = DayAgenda.reminders(tomorrow: (byDay[tomorrow] ?? []).filter { !$0.done },
                                    gear: DayAgenda.gearReminders(now: now, in: ctx), now: now)
        return PageEntry(date: now, noAppGroup: false, strip: strip, reminders: r.shown, hiddenReminders: r.hidden,
                         byDay: byDay, monthDays: monthDays, monthStart: monthStart, upcoming: Array(upcoming))
    }

    static func sample() -> PageEntry {
        let cal = DayAgenda.calendar
        let now = Date()
        let today = cal.startOfDay(for: now)
        let strip = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
        func at(_ h: Int) -> Date { cal.date(byAdding: .hour, value: h, to: today) ?? today }
        func it(_ t: String, _ c: String?, _ d: Date, _ k: DayAgenda.Kind = .todo, time: Bool = false, sub: String? = nil) -> DayAgenda.Item {
            DayAgenda.Item(id: UUID(), kind: k, title: t, colorKey: c, done: false, date: d, hasTime: time, subtitle: sub)
        }
        var byDay: [Date: [DayAgenda.Item]] = [:]
        byDay[today] = [it("開會", "blue", at(14), time: true, sub: "學校"), it("交統計報告", nil, today, sub: "學校"),
                        it("剪預告", "purple", today, .milestone, sub: "短片"), it("買電池", "green", today)]
        if strip.count > 2 { byDay[strip[1]] = [it("繳交企劃書", "red", strip[1])]
                             byDay[strip[2]] = [it("拍攝日", "purple", strip[2], .milestone, sub: "短片")] }
        let r = DayAgenda.reminders(tomorrow: byDay[strip[1]] ?? [], gear: [], now: now)
        return PageEntry(date: now, noAppGroup: false, strip: strip, reminders: r.shown, hiddenReminders: r.hidden,
                         byDay: byDay, monthDays: DayAgenda.monthGrid(containing: now),
                         monthStart: cal.dateInterval(of: .month, for: now)?.start ?? today,
                         upcoming: byDay.keys.sorted().flatMap { byDay[$0] ?? [] }.prefix(3).map { $0 })
    }
}

struct PageProvider: TimelineProvider {
    func placeholder(in context: Context) -> PageEntry { PageData.sample() }

    func getSnapshot(in context: Context, completion: @escaping (PageEntry) -> Void) {
        completion(context.isPreview ? PageData.sample() : PageData.load(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PageEntry>) -> Void) {
        let now = Date()
        let cal = Calendar.current
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
        // 現在＋過午夜各一筆；30 分鐘後再讀（時間過了的待辦會變紅）
        let entries = [PageData.load(at: now), PageData.load(at: midnight.addingTimeInterval(1))]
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

// MARK: - 大型「週」（深色：頂部一行／今天要做／別忘了／一週）

private enum WeekPalette {
    static let bg = Color(red: 0.07, green: 0.07, blue: 0.08)
    static let text = Color.white
    static let dim = Color.white.opacity(0.55)
    static let faint = Color.white.opacity(0.32)
    static let orange = DrawerColor.orange.color
    static let red = DrawerColor.red.color
}

/// 今天要做的一行：勾選圈＋標題（＋灰色小字）＋右邊時間或「今天截止」
struct TodayRow: View {
    let item: DayAgenda.Item
    let now: Date

    var body: some View {
        let label = DayAgenda.dueLabel(item, now: now)
        HStack(spacing: 6) {
            lead
            Link(destination: pageDayURL(item.date)) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(WeekPalette.text)
                        .lineLimit(1).layoutPriority(2)
                    if let s = item.subtitle, !s.isEmpty, item.kind != .deadline {
                        Text(s).font(.system(size: 10)).foregroundStyle(WeekPalette.faint)
                            .lineLimit(1).layoutPriority(0)
                    }
                    Spacer(minLength: 4)
                    Text(label.text)
                        .font(.system(size: 11, weight: label.urgent ? .semibold : .medium))
                        .foregroundStyle(label.urgent ? WeekPalette.red : WeekPalette.dim)
                        .lineLimit(1).layoutPriority(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(height: 25)
    }

    @ViewBuilder private var lead: some View {
        if item.kind == .todo {
            Button(intent: ToggleTodoIntent(id: item.id)) {
                Image(systemName: "circle").font(.system(size: 17, weight: .light))
                    .foregroundStyle(pageColor(item).opacity(0.9))
                    .frame(width: 24, height: 25)
            }
            .buttonStyle(.plain)
        } else {
            Image(systemName: item.kind == .milestone ? "diamond" : "flag")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(pageColor(item))
                .frame(width: 24, height: 25)
        }
    }
}

/// 別忘了：橘色底區塊（明天截止的事、要帶的器材），最多 3 行
struct ReminderBlock: View {
    let rows: [DayAgenda.Reminder]
    let hidden: Int

    private let ink = Color.black.opacity(0.85)
    private let inkSoft = Color.black.opacity(0.6)

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: "bell.fill").font(.system(size: 10, weight: .bold))
                Text("別忘了").font(.system(size: 12, weight: .heavy))
                Spacer()
                if hidden > 0 { Text("還有 \(hidden) 件").font(.system(size: 10, weight: .semibold)).foregroundStyle(inkSoft) }
            }
            .foregroundStyle(ink)
            ForEach(rows) { r in
                Link(destination: r.noteID.map { URL(string: "lazytodo://note/\($0.uuidString)")! } ?? pageDayURL(r.date)) {
                    HStack(spacing: 6) {
                        Text(r.text).font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                            .lineLimit(1).layoutPriority(2)
                        Spacer(minLength: 4)
                        Text(r.tag).font(.system(size: 11, weight: .medium)).foregroundStyle(inkSoft)
                            .lineLimit(1).layoutPriority(3)
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WeekPalette.orange, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct WeekFocusView: View {
    let entry: PageEntry

    var body: some View {
        let cal = Calendar.current
        let items = entry.open(entry.today)
        // 別忘了有 3 行時，今天少放一件，免得小螢幕擠不下
        let cap = entry.reminders.count >= 3 ? 4 : 5
        let shown = Array(items.prefix(cap))
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("週\(weekdayName(entry.today)) \(cal.component(.month, from: entry.today))/\(cal.component(.day, from: entry.today))")
                    .font(.system(size: 17, weight: .bold)).foregroundStyle(WeekPalette.text)
                Spacer()
                Text("今天 \(items.count) 件")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(WeekPalette.orange)
            }
            VStack(spacing: 0) {
                if shown.isEmpty {
                    Text("今天沒有要做的事").font(.system(size: 13)).foregroundStyle(WeekPalette.dim)
                        .frame(maxWidth: .infinity, minHeight: 50)
                } else {
                    ForEach(shown) { TodayRow(item: $0, now: entry.date) }
                    if items.count > shown.count {
                        Text("還有 \(items.count - shown.count) 件")
                            .font(.system(size: 10)).foregroundStyle(WeekPalette.faint)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 30)
                    }
                }
            }
            .padding(.top, 6)
            Spacer(minLength: 6)
            if !entry.reminders.isEmpty {
                ReminderBlock(rows: entry.reminders, hidden: entry.hiddenReminders)
                Spacer(minLength: 8)
            }
            HStack(spacing: 3) {
                ForEach(entry.strip, id: \.self) { dayCell($0) }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    /// 一週的一天：星期、日期、件數；有專案期限標紅、里程碑用專案色
    private func dayCell(_ d: Date) -> some View {
        let cal = Calendar.current
        let isToday = cal.isDate(d, inSameDayAs: entry.today)
        let open = entry.open(d)
        var accent: Color? = nil
        if open.contains(where: { $0.kind == .deadline }) {
            accent = WeekPalette.red
        } else if let m = open.first(where: { $0.kind == .milestone }) {
            accent = pageColor(m)
        }
        return Link(destination: pageDayURL(d)) {
            VStack(spacing: 2) {
                Text(weekdayName(d)).font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isToday ? WeekPalette.orange : WeekPalette.dim)
                Text("\(cal.component(.day, from: d))").font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(WeekPalette.text)
                Text(open.isEmpty ? "·" : "\(open.count)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(open.isEmpty ? WeekPalette.faint : (accent ?? WeekPalette.text.opacity(0.8)))
                    .frame(minWidth: 20, minHeight: 15)
                    .background((accent ?? .clear).opacity(open.isEmpty ? 0 : 0.22), in: Capsule())
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(isToday ? Color.white.opacity(0.1) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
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
                                let due = DayAgenda.dueLabel(it, now: entry.date, withDay: true)
                                Text(due.text).font(.system(size: 11, weight: due.urgent ? .semibold : .regular))
                                    .foregroundStyle(due.urgent ? AnyShapeStyle(DrawerColor.red.color) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                                    .lineLimit(1)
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
        .containerBackground(for: .widget) {
            if family == .systemLarge { WeekPalette.bg } else { Color(uiColor: .systemBackground) }
        }
    }
}

struct WeekFocusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WeekFocusWidget", provider: PageProvider()) { PageWidgetView(entry: $0) }
            .configurationDisplayName("週")
            .description("今天要做什麼、別忘了什麼、這週每天幾件；點圈圈直接完成。")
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
