import SwiftUI
import SwiftData
import WidgetKit
import AppIntents

// 小工具第四版：大型「週」＝照草稿 docs/design/widget-large-draft.png 的深色版面（今天要做／別忘了／一週）；中型「月」＝月曆＋接下來（跟系統淺色／深色）。

// MARK: - 資料

struct PageEntry: TimelineEntry {
    let date: Date
    let noAppGroup: Bool
    let strip: [Date]                // 週：今天起 7 天（大型畫面用明天起 6 天）
    let reminders: [DayAgenda.Reminder]   // 週：別忘了（明天截止的事＋要帶的器材）
    let hiddenReminders: Int
    let byDay: [Date: [DayAgenda.Item]]
    let monthDays: [Date]
    let monthStart: Date
    let upcoming: [DayAgenda.Item]   // 月：接下來的期限
    var later: [DayAgenda.Item] = [] // 週：後天起的事（一週下面的「接下來」）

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
        let dayAfter = cal.date(byAdding: .day, value: 2, to: today) ?? today
        let later = byDay.keys.filter { $0 >= dayAfter }.sorted()
            .flatMap { k in (byDay[k] ?? []).filter { !$0.done } }
            .prefix(8)
        let r = DayAgenda.reminders(tomorrow: (byDay[tomorrow] ?? []).filter { !$0.done },
                                    gear: DayAgenda.gearReminders(now: now, in: ctx), now: now)
        return PageEntry(date: now, noAppGroup: false, strip: strip, reminders: r.shown, hiddenReminders: r.hidden,
                         byDay: byDay, monthDays: monthDays, monthStart: monthStart, upcoming: Array(upcoming),
                         later: Array(later))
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
                         upcoming: byDay.keys.sorted().flatMap { byDay[$0] ?? [] }.prefix(3).map { $0 },
                         later: byDay.keys.filter { $0 >= strip[2] }.sorted().flatMap { byDay[$0] ?? [] })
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

// MARK: - 大型「週」（照 docs/design/widget-large-draft.png：頂列／今天要做／別忘了／一週，由上往下緊排，多的空間留在最下面）

private extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// 草稿的配色（固定深色，不跟系統）
private enum WeekPalette {
    static let bg = Color(hex: 0x1C1C1E)
    static let text = Color.white
    static let gray = Color(hex: 0x8E8E93)      // 小標、星期、人名
    static let rule = Color(hex: 0x2C2C2E)      // 分隔線
    static let orange = Color(hex: 0xFF9F0A)    // 今天 N 件、別忘了、有期限的那天
    static let purple = Color(hex: 0xBF5AF2)    // 圈圈、一般件數
    static let red = Color(hex: 0xFF453A)       // 今天截止／時間
    static let none = Color(hex: 0x636366)      // 沒事情的「–」
    static let remindBG = Color(hex: 0x3A2A0A)
    static let remindDim = Color(hex: 0xD1D1D6)
}

/// 今天要做的一行：紫色空心圈＋標題（＋灰色小字）＋右邊紅字「今天截止」或時間
struct TodayRow: View {
    let item: DayAgenda.Item
    let divider: Bool

    var body: some View {
        HStack(spacing: 10) {
            lead
            Link(destination: pageDayURL(item.date)) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(WeekPalette.text)
                        .lineLimit(1).layoutPriority(2)
                    if let s = item.subtitle, !s.isEmpty, item.kind != .deadline {
                        Text(s).font(.system(size: 11)).foregroundStyle(WeekPalette.gray)
                            .lineLimit(1).layoutPriority(0)
                    }
                    Spacer(minLength: 6)
                    Text(DayAgenda.todayTag(item))
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(WeekPalette.red)
                        .lineLimit(1).fixedSize().layoutPriority(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) {
            if divider { Rectangle().fill(WeekPalette.rule).frame(height: 1) }
        }
    }

    /// 待辦的圈圈點了＝完成；里程碑、期限的圈圈只顯示（它們不是待辦，不能在小工具上勾）
    @ViewBuilder private var lead: some View {
        let ring = Circle().strokeBorder(WeekPalette.purple, lineWidth: 2).frame(width: 18, height: 18)
        if item.kind == .todo {
            Button(intent: ToggleTodoIntent(id: item.id)) {
                ring.contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(.plain)
        } else {
            ring
        }
    }
}

/// 別忘了：深色底圓角區塊，橘色小標，第一行白字、之後淺灰
struct ReminderBlock: View {
    let rows: [DayAgenda.Reminder]
    let hidden: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("別忘了").font(.system(size: 11, weight: .bold)).foregroundStyle(WeekPalette.orange)
                Spacer(minLength: 6)
                // 草稿沒畫：超過 3 行的件數，11pt 淺灰
                if hidden > 0 {
                    Text("還有 \(hidden) 件").font(.system(size: 11)).foregroundStyle(WeekPalette.remindDim)
                }
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                Link(destination: r.noteID.map { URL(string: "lazytodo://note/\($0.uuidString)")! } ?? pageDayURL(r.date)) {
                    Text(r.line).font(.system(size: 13))
                        .foregroundStyle(i == 0 ? WeekPalette.text : WeekPalette.remindDim)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, i == 0 ? 3 : 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WeekPalette.remindBG, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct WeekFocusView: View {
    let entry: PageEntry

    var body: some View {
        // 由大到小試，第一個放得下的就用：今天清單（最多 5）優先，「接下來」先被縮掉，
        // 所以先固定今天的件數、把接下來從多試到 0，再少放一件今天。只放整行，不會裁半行。
        ViewThatFits(in: .vertical) {
            ForEach(fits, id: \.self) { layout(cap: $0.cap, next: $0.next) }
        }
        .environment(\.colorScheme, .dark)
    }

    private struct Fit: Hashable { let cap: Int; let next: Int }

    private var fits: [Fit] {
        let maxCap = max(1, min(5, entry.open(entry.today).count))
        let maxNext = min(6, entry.later.count)
        return stride(from: maxCap, through: 1, by: -1).flatMap { c in
            stride(from: maxNext, through: 0, by: -1).map { Fit(cap: c, next: $0) }
        }
    }

    private func layout(cap: Int, next: Int) -> some View {
        let cal = Calendar.current
        let items = entry.open(entry.today)
        let shown = Array(items.prefix(cap))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("週\(weekdayName(entry.today)) \(cal.component(.month, from: entry.today))/\(cal.component(.day, from: entry.today))")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(WeekPalette.text)
                Spacer()
                Text("今天 \(items.count) 件")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(WeekPalette.orange)
            }
            Text("今天要做").font(.system(size: 11)).tracking(0.5).foregroundStyle(WeekPalette.gray)
                .padding(.top, 10)
            VStack(spacing: 0) {
                if shown.isEmpty {
                    Text("今天沒有要做的事").font(.system(size: 13)).foregroundStyle(WeekPalette.gray)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 7)
                } else {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, it in
                        TodayRow(item: it, divider: i < shown.count - 1)
                    }
                    // 草稿沒畫：放不下的件數，用小標同款 11pt 灰字，對齊標題
                    if items.count > shown.count {
                        Text("還有 \(items.count - shown.count) 件")
                            .font(.system(size: 11)).foregroundStyle(WeekPalette.gray)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 28).padding(.bottom, 2)
                    }
                }
            }
            .padding(.top, 4)
            if !entry.reminders.isEmpty {
                ReminderBlock(rows: entry.reminders, hidden: entry.hiddenReminders).padding(.top, 8)
            }
            HStack(spacing: 0) {
                let days = Array(entry.strip.dropFirst())   // 明天起 6 天
                ForEach(days.indices, id: \.self) { i in
                    if i > 0 { Spacer(minLength: 0) }
                    dayCell(days[i])
                }
            }
            .padding(.top, 10)
            if next > 0 { laterSection(Array(entry.later.prefix(next))) }
        }
    }

    /// 接下來：細線＋「接下來」小標，每行左邊固定寬灰色「12/14 一」、右邊 13pt 白字（照 docs/design/widget-large-next.png）
    private func laterSection(_ rows: [DayAgenda.Item]) -> some View {
        let cal = Calendar.current
        return VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(WeekPalette.rule).frame(height: 1).padding(.top, 12)
            Text("接下來").font(.system(size: 11)).tracking(0.5).foregroundStyle(WeekPalette.gray)
                .padding(.top, 8).padding(.bottom, 4)
            ForEach(rows) { it in
                Link(destination: pageDayURL(it.date)) {
                    HStack(spacing: 10) {
                        Text("\(cal.component(.month, from: it.date))/\(cal.component(.day, from: it.date)) \(weekdayName(it.date))")
                            .font(.system(size: 13)).foregroundStyle(WeekPalette.gray)
                            .lineLimit(1).frame(width: 54, alignment: .leading)
                        Text(it.title).font(.system(size: 13)).foregroundStyle(WeekPalette.text).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    /// 一週的一天：星期、日期、件數。有專案期限的那天橘色、有里程碑用專案色、其他紫色、沒事情「–」灰。
    private func dayCell(_ d: Date) -> some View {
        let cal = Calendar.current
        let open = entry.open(d)
        let color: Color
        if open.isEmpty {
            color = WeekPalette.none
        } else if open.contains(where: { $0.kind == .deadline }) {
            color = WeekPalette.orange
        } else if let m = open.first(where: { $0.kind == .milestone }), let key = m.colorKey {
            color = DrawerColor.color(for: key)
        } else {
            color = WeekPalette.purple
        }
        return Link(destination: pageDayURL(d)) {
            VStack(spacing: 1) {
                Text(weekdayName(d)).font(.system(size: 10)).foregroundStyle(WeekPalette.gray)
                Text("\(cal.component(.day, from: d))").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(WeekPalette.text)
                Text(open.isEmpty ? "–" : "\(open.count)").font(.system(size: 10)).foregroundStyle(color)
            }
            .frame(minWidth: 22)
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
