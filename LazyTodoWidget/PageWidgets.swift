import SwiftUI
import SwiftData
import WidgetKit
import AppIntents

// 小工具第四版：大型「週」＝照草稿 docs/design/widget-large-draft.png 的深色版面（今天要做／別忘了／一週）；中型「月」＝月曆＋接下來（跟系統淺色／深色）。

// MARK: - 資料

struct PageEntry: TimelineEntry {
    let date: Date
    let noAppGroup: Bool
    let strip: [Date]                // 今天起 7 天（大型「這週」改用後天起，見 WeekFocusView.weekDays）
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

// MARK: - 「週」：大型＋iOS 27 直式特大（頂列／今天要做／別忘了／這週；特大下面再加月曆＋接下來）

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// 草稿的配色（固定深色，不跟系統）
enum WeekPalette {
    static let bg = Color(hex: 0x1C1C1E)
    static let text = Color.white
    static let gray = Color(hex: 0x8E8E93)      // 小標、星期、人名
    static let rule = Color(hex: 0x2C2C2E)      // 分隔線
    static let ruleXL = Color(hex: 0x3A3A3C)    // 特大的分隔線
    static let orange = Color(hex: 0xFF9F0A)    // 今天 N 件、別忘了、有期限的那天
    static let purple = Color(hex: 0xBF5AF2)    // 圈圈、一般件數
    static let red = Color(hex: 0xFF453A)       // 今天截止／時間
    static let none = Color(hex: 0x636366)      // 沒事情的「–」
    static let remindBG = Color(hex: 0x3A2A0A)
    static let remindDim = Color(hex: 0xD1D1D6)
}

/// 「週」各尺寸的字級和間距：大型照 docs/design/widget-large-week-16plus.html，特大照 docs/design/widget-xl-draft.html
struct WeekMetrics {
    var date: CGFloat = 15, count: CGFloat = 13
    var label: CGFloat = 11                 // 今天要做、這週、別忘了的小標
    var labelGap: CGFloat = 10              // 頂列和「今天要做」之間
    var listTop: CGFloat = 4                // 「今天要做」和第一行之間
    var title: CGFloat = 16, tag: CGFloat = 11, due: CGFloat = 12
    var rowPad: CGFloat = 7, rowMax: CGFloat = 44, ringGap: CGFloat = 8
    var line: CGFloat = 13, remindPad: CGFloat = 8, remindTop: CGFloat = 8
    var weekText: CGFloat = 13, weekPad: CGFloat = 5, weekMax: CGFloat = 36, weekTop: CGFloat = 10
    var rule = WeekPalette.rule

    static let large = WeekMetrics()
    static let xl = WeekMetrics(date: 19, count: 15, label: 12, labelGap: 6, listTop: 2, title: 17, tag: 12, due: 13,
                                rowPad: 6, rowMax: 46, ringGap: 10, line: 14, remindPad: 6, remindTop: 6,
                                weekText: 14, weekPad: 6, weekMax: 40, weekTop: 8, rule: WeekPalette.ruleXL)
}

/// 今天要做的一行：紫色空心圈＋標題（＋灰色小字）＋右邊紅字「今天截止」或時間
struct TodayRow: View {
    let item: DayAgenda.Item
    let divider: Bool
    var m = WeekMetrics.large

    var body: some View {
        HStack(spacing: m.ringGap) {
            lead
            Link(destination: pageDayURL(item.date)) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.title)
                        .font(.system(size: m.title, weight: .semibold)).foregroundStyle(WeekPalette.text)
                        .lineLimit(1).layoutPriority(2)
                    if let s = item.subtitle, !s.isEmpty, item.kind != .deadline {
                        Text(s).font(.system(size: m.tag)).foregroundStyle(WeekPalette.gray)
                            .lineLimit(1).layoutPriority(0)
                    }
                    Spacer(minLength: 6)
                    Text(DayAgenda.todayTag(item))
                        .font(.system(size: m.due, weight: .semibold)).foregroundStyle(WeekPalette.red)
                        .lineLimit(1).fixedSize().layoutPriority(3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, m.rowPad)
        // 版面有多的高度時，行會按比例長高（有上限），把小工具填滿而不是空在底部
        .frame(maxHeight: m.rowMax)
        .overlay(alignment: .bottom) {
            if divider { Rectangle().fill(m.rule).frame(height: 1) }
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
    var m = WeekMetrics.large

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("別忘了").font(.system(size: m.label, weight: .bold)).foregroundStyle(WeekPalette.orange)
                Spacer(minLength: 6)
                // 草稿沒畫：超過 3 行的件數，小標字級、淺灰
                if hidden > 0 {
                    Text("還有 \(hidden) 件").font(.system(size: m.label)).foregroundStyle(WeekPalette.remindDim)
                }
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                Link(destination: r.noteID.map { URL(string: "lazytodo://note/\($0.uuidString)")! } ?? pageDayURL(r.date)) {
                    Text(r.line).font(.system(size: m.line))
                        .foregroundStyle(i == 0 ? WeekPalette.text : WeekPalette.remindDim)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, m.remindPad)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WeekPalette.remindBG, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// 試哪些組合（由多到少）：先縮下面的區塊——接下來 → 這週 → 別忘了 → 這週收光 → 最後才少列今天要做。
/// 標題列不在這裡面，永遠固定在最上面。只放整行，不裁半行。
private struct WeekFit: Hashable { var cap: Int; var rem: Int; var days: Int; var next: Int }

private func weekFits(_ entry: PageEntry, xl: Bool) -> [WeekFit] {
    var f = WeekFit(cap: max(1, min(5, entry.open(entry.today).count)), rem: entry.reminders.count,
                    days: 6, next: xl ? 3 : 0)
    var out = [f]
    if xl { while f.next > 1 { f.next -= 1; out.append(f) } }
    while f.days > 3 { f.days -= 1; out.append(f) }
    while f.rem > 1 { f.rem -= 1; out.append(f) }
    while f.days > 0 { f.days -= 1; out.append(f) }
    while f.cap > 1 { f.cap -= 1; out.append(f) }
    if f.rem > 0 { f.rem = 0; out.append(f) }
    if f.next > 0 { f.next = 0; out.append(f) }
    return out
}

/// 這週：後天起連續 n 天（明天已在「別忘了」）
private func weekDays(_ entry: PageEntry, _ n: Int) -> [Date] {
    (0..<n).compactMap { Calendar.current.date(byAdding: .day, value: $0 + 2, to: entry.today) }
}

/// 「週」頂列：週日 12/13＋今天 N 件。固定在最上面，不參與縮減。
struct WeekHeader: View {
    let entry: PageEntry
    var m = WeekMetrics.large

    var body: some View {
        let cal = Calendar.current
        HStack(alignment: .firstTextBaseline) {
            Text("週\(weekdayName(entry.today)) \(cal.component(.month, from: entry.today))/\(cal.component(.day, from: entry.today))")
                .font(.system(size: m.date, weight: .semibold)).foregroundStyle(WeekPalette.text)
                .lineLimit(1)
            Spacer()
            Text("今天 \(entry.open(entry.today).count) 件")
                .font(.system(size: m.count)).foregroundStyle(WeekPalette.orange)
                .lineLimit(1)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// 「週」頂列下面：今天要做／別忘了／這週。大型、特大共用，只差字級間距。
struct WeekTopSection: View {
    let entry: PageEntry
    let cap: Int
    var rem: Int = 3
    let days: [Date]
    var m = WeekMetrics.large

    var body: some View {
        let items = entry.open(entry.today)
        let shown = Array(items.prefix(cap))
        let remRows = Array(entry.reminders.prefix(rem))
        VStack(alignment: .leading, spacing: 0) {
            Text("今天要做").font(.system(size: m.label)).tracking(0.5).foregroundStyle(WeekPalette.gray)
                .padding(.top, m.labelGap)
            VStack(spacing: 0) {
                if shown.isEmpty {
                    Text("今天沒有要做的事").font(.system(size: m.line)).foregroundStyle(WeekPalette.gray)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, m.rowPad)
                } else {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, it in
                        TodayRow(item: it, divider: i < shown.count - 1, m: m)
                    }
                    // 草稿沒畫：放不下的件數，小標字級灰字，對齊標題
                    if items.count > shown.count {
                        Text("還有 \(items.count - shown.count) 件")
                            .font(.system(size: m.label)).foregroundStyle(WeekPalette.gray)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 18 + m.ringGap).padding(.bottom, 2)
                    }
                }
            }
            .padding(.top, m.listTop)
            if !remRows.isEmpty {
                ReminderBlock(rows: remRows, hidden: entry.hiddenReminders + entry.reminders.count - remRows.count, m: m)
                    .padding(.top, m.remindTop)
            }
            if !days.isEmpty { weekList }
        }
    }

    /// 這週：灰色小標，每天一行：左邊固定寬「日 13」、6pt 色點、那天的事用「、」接成一行；沒事只寫灰色「–」。
    private var weekList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("這週").font(.system(size: m.label)).tracking(0.5).foregroundStyle(WeekPalette.gray)
                .padding(.top, m.weekTop).padding(.bottom, 2)
            ForEach(Array(days.enumerated()), id: \.element) { i, d in
                weekRow(d).frame(maxHeight: m.weekMax).overlay(alignment: .bottom) {
                    if i < days.count - 1 { Rectangle().fill(m.rule).frame(height: 1) }
                }
            }
        }
    }

    private func weekRow(_ d: Date) -> some View {
        let open = entry.open(d)
        return Link(destination: pageDayURL(d)) {
            HStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(weekdayName(d)).font(.system(size: 10)).foregroundStyle(WeekPalette.gray)
                    Text("\(Calendar.current.component(.day, from: d))").font(.system(size: 14, weight: .bold))
                        .foregroundStyle(WeekPalette.text)
                }
                .frame(width: 44, alignment: .leading)
                if open.isEmpty {
                    Text("–").font(.system(size: m.weekText)).foregroundStyle(WeekPalette.none)
                } else {
                    Circle().fill(dayColor(open)).frame(width: 6, height: 6)
                    Text(open.map(\.title).joined(separator: "、"))
                        .font(.system(size: m.weekText)).foregroundStyle(WeekPalette.text)
                        .lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, m.weekPad)
        }
    }
}

/// 那天的顏色：有專案期限橘、有里程碑用專案色、其他紫
private func dayColor(_ open: [DayAgenda.Item]) -> Color {
    if open.contains(where: { $0.kind == .deadline }) { return WeekPalette.orange }
    if let m = open.first(where: { $0.kind == .milestone }), let key = m.colorKey { return DrawerColor.color(for: key) }
    return WeekPalette.purple
}

/// 大型「週」（364×382 等）
struct WeekFocusView: View {
    let entry: PageEntry

    var body: some View {
        // 標題列固定在最上面；下面由多到少試，第一個放得下的就用，選定後多的高度由今天、這週的行按比例分掉
        VStack(alignment: .leading, spacing: 0) {
            WeekHeader(entry: entry)
            ViewThatFits(in: .vertical) {
                ForEach(weekFits(entry, xl: false), id: \.self) { f in
                    WeekTopSection(entry: entry, cap: f.cap, rem: f.rem, days: weekDays(entry, f.days))
                }
            }
        }
        // 保險：萬一還是太高，只裁掉最下面，標題不會被往上推出去
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .clipped()
        .environment(\.colorScheme, .dark)
    }
}

/// iOS 27 直式特大（約 364×594）：上半＝大型內容（字級較大），細線，下半 170 高＝月曆＋接下來（從這週最後一天之後開始）
struct WeekXLView: View {
    let entry: PageEntry

    var body: some View {
        // 標題列固定在最上面；下面由多到少試（先縮接下來、這週、別忘了，最後才少列今天要做）
        VStack(spacing: 0) {
            WeekHeader(entry: entry, m: .xl)
                .padding(.top, 16).padding(.horizontal, 18)
            ViewThatFits(in: .vertical) {
                ForEach(weekFits(entry, xl: true), id: \.self) { f in
                    let days = weekDays(entry, f.days)
                    VStack(spacing: 0) {
                        WeekTopSection(entry: entry, cap: f.cap, rem: f.rem, days: days, m: .xl)
                            .padding(.horizontal, 18).padding(.bottom, 6)
                        Rectangle().fill(WeekPalette.ruleXL).frame(height: 1).padding(.horizontal, 18)
                        XLBottom(entry: entry, after: days.last ?? Calendar.current.date(byAdding: .day, value: 1, to: entry.today) ?? entry.today,
                                 count: f.next)
                            .frame(height: 176)
                    }
                }
            }
        }
        // 保險：萬一還是太高，只裁掉最下面，標題不會被往上推出去
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .clipped()
        .environment(\.colorScheme, .dark)
    }
}

/// 特大下半：左月曆（週一開頭）、右「接下來」3 件
struct XLBottom: View {
    let entry: PageEntry
    let after: Date
    var count = 3

    private var next: [DayAgenda.Item] {
        let cal = Calendar.current
        let from = cal.startOfDay(for: after)
        return entry.byDay.keys.filter { $0 > from }.sorted()
            .flatMap { k in entry.open(k) }
            .prefix(count).map { $0 }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            grid.frame(width: 150)
            if count > 0 { nextList }
        }
        .padding(.vertical, 14).padding(.horizontal, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var nextList: some View {
            VStack(alignment: .leading, spacing: 6) {
                Text("接下來").font(.system(size: 12)).foregroundStyle(WeekPalette.gray)
                if next.isEmpty {
                    Text("之後沒有排事情").font(.system(size: 14)).foregroundStyle(WeekPalette.gray)
                }
                ForEach(next) { it in
                    Link(destination: pageDayURL(it.date)) {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 1.5).fill(pageColor(it)).frame(width: 3)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(it.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(WeekPalette.text)
                                    .lineLimit(1)
                                Text(nextDate(it)).font(.system(size: 11)).foregroundStyle(WeekPalette.gray).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 「12/23 週三」，有時間的待辦加「 14:00」
    private func nextDate(_ it: DayAgenda.Item) -> String {
        let cal = Calendar.current
        let base = "\(cal.component(.month, from: it.date))/\(cal.component(.day, from: it.date)) 週\(weekdayName(it.date))"
        return it.kind == .todo && it.hasTime ? base + " " + DayAgenda.timeText(it.date) : base
    }

    private var grid: some View {
        let cal = DayAgenda.calendar
        let days = entry.monthDays
        let rows = stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }
        return VStack(spacing: 0) {
            Text("\(cal.component(.month, from: entry.monthStart)) 月")
                .font(.system(size: 13, weight: .bold)).foregroundStyle(WeekPalette.red)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 2)
            HStack(spacing: 0) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) {
                    Text($0).font(.system(size: 9)).foregroundStyle(WeekPalette.gray).frame(maxWidth: .infinity)
                }
            }
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: 0) {
                    ForEach(rows[r], id: \.self) { cell($0) }
                }
            }
        }
    }

    @ViewBuilder private func cell(_ d: Date) -> some View {
        let cal = DayAgenda.calendar
        let inMonth = cal.isDate(d, equalTo: entry.monthStart, toGranularity: .month)
        let isToday = cal.isDate(d, inSameDayAs: entry.today)
        let dots = inMonth ? Array(entry.open(d).prefix(2)) : []
        let content = VStack(spacing: 0) {
            Text(inMonth ? "\(cal.component(.day, from: d))" : "")
                .font(.system(size: 10, weight: isToday ? .bold : .regular))
                .foregroundStyle(isToday ? Color.black : (d < entry.today ? WeekPalette.gray : WeekPalette.text))
                .frame(width: 16, height: 16)
                .background(isToday ? Color.white : Color.clear, in: Circle())
            HStack(spacing: 2) {
                ForEach(dots) { Circle().fill(pageColor($0)).frame(width: 3, height: 3) }
            }
            .frame(height: 3)
        }
        .frame(maxWidth: .infinity, minHeight: 19, maxHeight: 19)
        if inMonth { Link(destination: pageDayURL(d)) { content } } else { content }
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
                    .padding(isWeek ? 16 : 0)
            } else if isXL {
                WeekXLView(entry: entry)
            } else if family == .systemLarge {
                // 邊距照草稿 docs/design/widget-large-week-16plus.html：上下 14、左右 16（小工具已關掉系統預設邊距）
                WeekFocusView(entry: entry).padding(.vertical, 14).padding(.horizontal, 16)
            } else {
                MonthDeadlineView(entry: entry)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .containerBackground(for: .widget) {
            if isWeek { WeekPalette.bg } else { Color(uiColor: .systemBackground) }
        }
    }

    /// iOS 27 的直式特大
    private var isXL: Bool {
        if #available(iOSApplicationExtension 27.0, *) { return family == .systemExtraLargePortrait }
        return false
    }

    private var isWeek: Bool { family == .systemLarge || isXL }
}

struct WeekFocusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WeekFocusWidget", provider: PageProvider()) { PageWidgetView(entry: $0) }
            .contentMarginsDisabled()
            .configurationDisplayName("週")
            .description("今天要做什麼、別忘了什麼、這週每天幾件；點圈圈直接完成。")
            .supportedFamilies(Self.families)
    }

    /// iOS 27 以上多一個直式特大（大型＋月曆整合）；舊版只有大型
    static var families: [WidgetFamily] {
        if #available(iOSApplicationExtension 27.0, *) { return [.systemLarge, .systemExtraLargePortrait] }
        return [.systemLarge]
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
