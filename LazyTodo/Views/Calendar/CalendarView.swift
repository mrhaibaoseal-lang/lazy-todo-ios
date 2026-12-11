import SwiftUI
import SwiftData

/// 行事曆 C1：整月月曆（週一開頭）＋選中那天的清單。
struct CalendarView: View {
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var router: AppRouter
    @Query(sort: \TodoItem.createdAt) private var todos: [TodoItem]
    @Query private var projects: [Project]
    @Query private var notes: [Note]

    @State private var month = CalendarView.firstOfMonth(Date())
    @State private var selected = Calendar.current.startOfDay(for: Date())
    @State private var detailTodo: TodoItem?
    @State private var openedProject: Project?
    @State private var openedNote: Note?
    @State private var showAdd = false
    @State private var mode: Mode = .month

    enum Mode: String, CaseIterable, Identifiable {
        case month = "月", week = "週", agenda = "清單"
        var id: String { rawValue }
    }

    private var cal: Calendar {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }

    static func firstOfMonth(_ d: Date) -> Date {
        let c = Calendar.current
        return c.date(from: c.dateComponents([.year, .month], from: d)) ?? d
    }

    // MARK: - 資料

    struct DayItems {
        var todos: [TodoItem] = []
        var milestones: [Milestone] = []
        var deadlines: [Project] = []
        var notes: [Note] = []

        var isEmpty: Bool { todos.isEmpty && milestones.isEmpty && deadlines.isEmpty && notes.isEmpty }
    }

    private func items(on day: Date) -> DayItems {
        var r = DayItems()
        r.todos = todos.filter { t in
            guard t.showInCalendar, let d = t.dueDate else { return false }
            return cal.isDate(d, inSameDayAs: day)
        }
        // 沒完成的排前面、已完成（劃掉）的排最後；同一組內照時間（月、週、清單模式的當天清單都走這裡）
        .sorted { a, b in
            if a.isDone != b.isDone { return !a.isDone }
            return (a.dueDate ?? .distantPast) < (b.dueDate ?? .distantPast)
        }
        for p in projects where !p.finished {
            r.milestones += p.liveMilestones.filter { cal.isDate($0.date, inSameDayAs: day) }
            if let dl = p.deadline, cal.isDate(dl, inSameDayAs: day) { r.deadlines.append(p) }
        }
        r.milestones.sort { $0.date < $1.date }
        r.notes = notes.filter { n in
            guard !n.archived, !n.convertedToTodo, let d = n.dueDate else { return false }
            return cal.isDate(d, inSameDayAs: day)
        }
        return r
    }

    /// 這個月顯示的所有週（每週 7 天）。
    private var weeks: [[Date]] {
        if mode == .week { return [weekContaining(selected)] }
        guard let range = cal.range(of: .day, in: .month, for: month) else { return [] }
        let firstWeekday = cal.component(.weekday, from: month)
        let lead = (firstWeekday - cal.firstWeekday + 7) % 7
        guard let gridStart = cal.date(byAdding: .day, value: -lead, to: month) else { return [] }
        let total = Int(ceil(Double(lead + range.count) / 7.0)) * 7
        let days = (0..<total).compactMap { cal.date(byAdding: .day, value: $0, to: gridStart) }
        return stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }
    }

    private func weekContaining(_ d: Date) -> [Date] {
        let day = cal.startOfDay(for: d)
        let w = cal.component(.weekday, from: day)
        let lead = (w - cal.firstWeekday + 7) % 7
        let start = cal.date(byAdding: .day, value: -lead, to: day) ?? day
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
    }

    private var monthDays: [Date] {
        guard let range = cal.range(of: .day, in: .month, for: month) else { return [] }
        return range.compactMap { cal.date(byAdding: .day, value: $0 - 1, to: month) }
    }

    private var spanProjects: [Project] {
        projects.filter { !$0.finished && $0.startDate != nil && $0.deadline != nil }
    }

    // MARK: - 畫面

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    Picker("檢視", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if mode == .agenda {
                        agenda
                    } else {
                        weekdayHeader
                        grid
                        dayList
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 32)
            }
            .background(Theme.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $detailTodo) { TodoDetailSheet(todo: $0) }
            .sheet(item: $openedProject) { p in NavigationStack { ProjectDetailView(project: p) } }
            .sheet(item: $openedNote) { NoteDetailSheet(note: $0) }
            .sheet(isPresented: $showAdd) { CalendarAddSheet(day: selected) }
            .onAppear(perform: jumpFromWidget)
            .onChange(of: router.calendarDay) { _, _ in jumpFromWidget() }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(String(cal.component(.year, from: month)))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                Text(titleText)
                    .font(.system(size: 38, weight: .bold))
                    .foregroundStyle(.white)
            }
            Spacer()
            HStack(spacing: 10) {
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                Button("今天") { goToday() }
                    .font(.footnote.weight(.semibold))
                Button { shift(1) } label: { Image(systemName: "chevron.right") }
                Button { showAdd = true } label: { Image(systemName: "plus") }
            }
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 40)
            .glass(Capsule())
        }
        .padding(.top, 12)
    }

    private var titleText: String {
        guard mode == .week, let f = weekContaining(selected).first, let l = weekContaining(selected).last else {
            return "\(cal.component(.month, from: month)) 月"
        }
        let fm = cal.component(.month, from: f), lm = cal.component(.month, from: l)
        let fd = cal.component(.day, from: f), ld = cal.component(.day, from: l)
        return fm == lm ? "\(fm)月\(fd)–\(ld)日" : "\(fm)/\(fd)–\(lm)/\(ld)"
    }

    private func shift(_ delta: Int) {
        if mode == .week {
            guard let d = cal.date(byAdding: .day, value: 7 * delta, to: selected) else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                selected = cal.startOfDay(for: d)
                month = Self.firstOfMonth(d)
            }
            return
        }
        guard let m = cal.date(byAdding: .month, value: delta, to: month) else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            month = m
            // 選中的日期跟著換月（沿用同一天，超過就取月底）
            let day = cal.component(.day, from: selected)
            let maxDay = cal.range(of: .day, in: .month, for: m)?.count ?? 28
            var comps = cal.dateComponents([.year, .month], from: m)
            comps.day = min(day, maxDay)
            selected = cal.date(from: comps) ?? m
        }
    }

    /// 小工具點了某天：切到月檢視並選那天。
    private func jumpFromWidget() {
        guard let d = router.calendarDay else { return }
        router.calendarDay = nil
        if mode == .agenda { mode = .month }
        month = Self.firstOfMonth(d)
        selected = cal.startOfDay(for: d)
    }

    private func goToday() {
        withAnimation {
            month = Self.firstOfMonth(Date())
            selected = cal.startOfDay(for: Date())
        }
    }

    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { w in
                Text(w)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.tertiary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var grid: some View {
        VStack(spacing: 4) {
            ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                weekRow(week)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 30)
                .onEnded { v in
                    let dx = v.translation.width, dy = v.translation.height
                    if abs(dx) > abs(dy), abs(dx) > 50 { shift(dx < 0 ? 1 : -1) }
                    else if abs(dy) > abs(dx), abs(dy) > 60 { shift(dy < 0 ? 1 : -1) }
                }
        )
    }

    private let rowHeight: CGFloat = 76

    private func weekRow(_ week: [Date]) -> some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 2) {
                ForEach(week, id: \.self) { day in
                    dayCell(day)
                }
            }
            spanBars(for: week)
        }
        .frame(height: rowHeight)
    }

    private func dayCell(_ day: Date) -> some View {
        let isToday = cal.isDateInToday(day)
        let isSelected = cal.isDate(day, inSameDayAs: selected)
        let inMonth = cal.isDate(day, equalTo: month, toGranularity: .month)
        let it = items(on: day)
        let dots = dotColors(it)
        let label = labelText(it)
        return Button {
            selected = cal.startOfDay(for: day)
            if !inMonth { month = Self.firstOfMonth(day) }
        } label: {
            VStack(spacing: 3) {
                Text("\(cal.component(.day, from: day))")
                    .font(.system(size: 15, weight: isToday ? .bold : .semibold))
                    .foregroundStyle(isSelected ? Color.black : (inMonth ? Color.white : Theme.tertiary))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(isSelected ? Color.white : .clear))
                HStack(spacing: 3) {
                    ForEach(Array(dots.prefix(3).enumerated()), id: \.offset) { _, c in
                        Circle().fill(c).frame(width: 5, height: 5)
                    }
                }
                .frame(height: 5)
                Text(label)
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(1)
                    .frame(height: 11)
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity)
            .frame(height: rowHeight - 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(isSelected ? 0.10 : 0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isToday ? Color.orange : .clear, lineWidth: 1.5)
            )
            .opacity(inMonth ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        // 把下面的待辦／里程碑按住拖到這一天，就改到這天（時間不變）
        .dropDestination(for: String.self) { items, _ in
            guard let s = items.first else { return false }
            return moveItem(s, to: day)
        }
    }

    private func moveItem(_ s: String, to day: Date) -> Bool {
        let parts = s.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let id = UUID(uuidString: parts[1]) else { return false }
        func shifted(_ d: Date) -> Date {
            let c = cal.dateComponents([.hour, .minute], from: d)
            return cal.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: day) ?? day
        }
        if parts[0] == "todo", let t = todos.first(where: { $0.id == id }) {
            t.dueDate = t.hasTime ? shifted(t.dueDate ?? day) : cal.startOfDay(for: day)
        } else if parts[0] == "ms", let m = projects.flatMap({ $0.liveMilestones }).first(where: { $0.id == id }) {
            m.date = m.hasTime ? shifted(m.date) : cal.startOfDay(for: day)
            ProjectOps.milestoneMoved(m, context: context)
        } else {
            return false
        }
        try? context.save()
        selected = cal.startOfDay(for: day)
        WidgetSync.refresh(context)
        Task { await ReviewScheduler.reschedule(context) }
        return true
    }

    private func dotColors(_ it: DayItems) -> [Color] {
        var colors: [Color] = []
        for t in it.todos where !t.isDone {
            colors.append(t.list.map { DrawerColor.color(for: $0.colorKey) } ?? Color.orange)
        }
        for m in it.milestones where !m.done {
            colors.append(DrawerColor.color(for: m.project?.colorKey))
        }
        for p in it.deadlines { colors.append(DrawerColor.color(for: p.colorKey)) }
        for _ in it.notes { colors.append(Color.gray) }
        return colors
    }

    private func labelText(_ it: DayItems) -> String {
        if let m = it.milestones.first { return m.title }
        if let p = it.deadlines.first { return p.name }
        return ""
    }

    /// 專案期間（開始→期限）在那週下方畫一條長條，可以跨多天。
    private func spanBars(for week: [Date]) -> some View {
        GeometryReader { geo in
            let colW = geo.size.width / 7
            ForEach(Array(spanProjects.prefix(2).enumerated()), id: \.element.id) { idx, p in
                if let s = p.startDate, let e = p.deadline,
                   let first = week.first, let last = week.last {
                    let start = max(cal.startOfDay(for: s), first)
                    let end = min(cal.startOfDay(for: e), last)
                    if start <= end {
                        let c0 = week.firstIndex { cal.isDate($0, inSameDayAs: start) } ?? 0
                        let c1 = week.firstIndex { cal.isDate($0, inSameDayAs: end) } ?? 6
                        Capsule()
                            .fill(DrawerColor.color(for: p.colorKey).opacity(0.85))
                            .frame(width: colW * CGFloat(c1 - c0 + 1) - 4, height: 3)
                            .offset(x: colW * CGFloat(c0) + 2, y: geo.size.height - 4 - CGFloat(idx) * 5)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: - 選中那天

    @ViewBuilder
    private var dayList: some View {
        let it = items(on: selected)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(cal.isDateInToday(selected) ? "今天" : DateText.mdE(selected))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                Spacer()
                Button { showAdd = true } label: {
                    Label("在這天新增", systemImage: "plus")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.orange)
                }
            }
            if it.isEmpty {
                Text("這天沒有安排")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                itemsCard(it)
                Text("按住一項拖到上面的日期，就能改日期").font(.caption2).foregroundStyle(Theme.tertiary)
            }
        }
    }

    /// 清單檢視：這個月有安排的每一天。
    @ViewBuilder
    private var agenda: some View {
        let days = monthDays.filter { !items(on: $0).isEmpty }
        if days.isEmpty {
            Text("這個月沒有安排")
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(days, id: \.self) { day in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(cal.isDateInToday(day) ? "今天 \(DateText.mdE(day))" : DateText.mdE(day))
                            .font(.headline)
                            .foregroundStyle(cal.isDateInToday(day) ? Color.orange : .white)
                        itemsCard(items(on: day))
                    }
                }
            }
        }
    }

    private func itemsCard(_ it: DayItems) -> some View {
        VStack(spacing: 0) {
            ForEach(it.milestones) { m in
                Button { openedProject = m.project } label: {
                    eventRow(color: DrawerColor.color(for: m.project?.colorKey), title: m.title,
                             detail: "里程碑・\(m.project?.name ?? "")", done: m.done)
                }
                .buttonStyle(.plain)
                .draggable("ms:\(m.id.uuidString)")
            }
            ForEach(it.deadlines) { p in
                Button { openedProject = p } label: {
                    eventRow(color: DrawerColor.color(for: p.colorKey), title: "\(p.name) \(p.deadlineLabel)",
                             detail: "專案期限", done: false)
                }
                .buttonStyle(.plain)
            }
            ForEach(it.todos) { t in
                TodoRow(todo: t, showDate: false) {
                    withAnimation { TodoOps.setDone(t, !t.isDone, in: context) }
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .onTapGesture { detailTodo = t }
                .draggable("todo:\(t.id.uuidString)")
            }
            ForEach(it.notes) { n in
                Button { openedNote = n } label: {
                    eventRow(color: .gray, title: n.headline, detail: "筆記", done: false)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func eventRow(color: Color, title: String, detail: String, done: Bool) -> some View {
        HStack(spacing: 12) {
            Circle().fill(color).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                    .foregroundStyle(done ? Theme.tertiary : .white)
                    .strikethrough(done)
                    .lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.tertiary)
        }
        .padding(14)
        .contentShape(Rectangle())
    }
}

/// 在某一天新增待辦（可以直接打「下午3點開會 #學校」）。
struct CalendarAddSheet: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("\(DateText.mdE(day)) 新增待辦") {
                    TextField("例如：下午3點開會 #學校", text: $text)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(save)
                }
            }
            .navigationTitle("新增")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("加入", action: save)
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        let cal = Calendar.current
        if let todo = TodoInput.makeTodo(from: raw, in: context) {
            // 句子裡沒有日期就用這一天；只有時間（沒說哪天）就把時間套到這一天
            let parsed = TodoInput.parse(raw)
            if parsed.date == nil {
                todo.dueDate = cal.startOfDay(for: day)
            } else if !parsed.rule.isRepeating, parsed.hasTime, !hasDateWord(raw), let d = todo.dueDate {
                let c = cal.dateComponents([.hour, .minute], from: d)
                todo.dueDate = cal.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: day)
            }
            try? context.save()
            WidgetSync.refresh(context)
            Task { await ReviewScheduler.reschedule(context) }
        }
        dismiss()
    }

    private func hasDateWord(_ s: String) -> Bool {
        ["今", "明", "後天", "週", "周", "星期", "禮拜", "/", "月", "天後"].contains { s.contains($0) }
    }
}
