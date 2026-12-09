import SwiftUI
import SwiftData

/// 待辦詳情 T2：往上滑出的 sheet。
struct TodoDetailSheet: View {
    @Bindable var todo: TodoItem

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TodoList.sortIndex) private var lists: [TodoList]
    @Query private var allNotes: [Note]
    @Query private var allProjects: [Project]

    @State private var newSubtask = ""
    @State private var openedNote: Note?
    @State private var openedProject: Project?
    @State private var showPicker = false

    private var cal: Calendar { Calendar.current }

    @State private var deleting = false

    var body: some View {
        if todo.isGone {
            Color.clear.onAppear { dismiss() }
        } else {
            mainBody
        }
    }

    private var mainBody: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    topBar
                    titleCard
                    quickDates
                    dateCard
                    optionsCard
                    subtasksCard
                    linksCard
                    Color.clear.frame(height: 70)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .bottom) { bottomBar }
            .sheet(item: $openedNote) { NoteDetailSheet(note: $0) }
            .sheet(item: $openedProject) { p in
                NavigationStack { ProjectDetailView(project: p) }
            }
        }
        .presentationDragIndicator(.visible)
        .onDisappear(perform: persist)
    }

    private func persist() {
        guard !deleting, !todo.isGone else { return }
        todo.title = todo.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if todo.title.isEmpty { todo.title = "（未命名）" }
        try? context.save()
        WidgetSync.refresh(context)
        Task { await ReviewScheduler.reschedule(context) }
    }

    // MARK: - 上方

    private var topBar: some View {
        HStack {
            Menu {
                Button("不放進清單") { todo.list = nil }
                ForEach(lists) { l in
                    Button(l.name) { todo.list = l }
                }
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(todo.list.map { DrawerColor.color(for: $0.colorKey) } ?? Theme.tertiary).frame(width: 9, height: 9)
                    Text(todo.list?.name ?? "沒有清單").font(.footnote.weight(.semibold))
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Theme.card, in: Capsule())
            }
            Spacer()
            Menu {
                Button(role: .destructive) {
                    // 先關畫面再刪，避免關閉時還去讀已刪掉的待辦而閃退
                    deleting = true
                    let t = todo, ctx = context
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        if !t.isGone { TodoOps.delete(t, in: ctx) }
                    }
                } label: { Label("刪除", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Theme.card, in: Circle())
            }
        }
        .padding(.top, 12)
    }

    private var titleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Button {
                    withAnimation { TodoOps.setDone(todo, !todo.isDone, in: context) }
                } label: {
                    Image(systemName: todo.isDone ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 34))
                        .foregroundStyle(todo.isDone ? Color.green : Theme.secondary)
                }
                .buttonStyle(.plain)
                TextField("標題", text: $todo.title, axis: .vertical)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
                Button { todo.isFlagged.toggle() } label: {
                    Image(systemName: todo.isFlagged ? "star.fill" : "star")
                        .font(.title3)
                        .foregroundStyle(todo.isFlagged ? Color.orange : Theme.secondary)
                }
                .buttonStyle(.plain)
            }
            TextField("備註", text: $todo.notes, axis: .vertical)
                .font(.body)
                .foregroundStyle(Theme.secondary)
                .padding(.leading, 46)
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - 日期

    private var quickDates: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("今晚") { setDay(cal.startOfDay(for: Date()), hour: 20) }
                chip("明天") { setDay(day(offset: 1)) }
                chip("週末") { setDay(nextWeekday(6)) }
                chip("下週") { setDay(nextWeekday(1)) }
                chip("挑日期…") {
                    if todo.dueDate == nil { setDay(cal.startOfDay(for: Date())) }
                    showPicker = true
                }
                if todo.dueDate != nil {
                    chip("清除日期") { todo.dueDate = nil; todo.hasTime = false }
                }
            }
        }
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Theme.card2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func day(offset: Int) -> Date {
        cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: Date())) ?? Date()
    }

    /// 下一個週幾（1＝週一…7＝週日），不含今天。
    private func nextWeekday(_ target: Int) -> Date {
        for i in 1...7 {
            let d = day(offset: i)
            let w = cal.component(.weekday, from: d)
            let mondayFirst = w == 1 ? 7 : w - 1
            if mondayFirst == target { return d }
        }
        return day(offset: 7)
    }

    private func setDay(_ d: Date, hour: Int? = nil) {
        if let hour {
            todo.dueDate = cal.date(bySettingHour: hour, minute: 0, second: 0, of: d)
            todo.hasTime = true
        } else if todo.hasTime, let old = todo.dueDate {
            let c = cal.dateComponents([.hour, .minute], from: old)
            todo.dueDate = cal.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: d)
        } else {
            todo.dueDate = cal.startOfDay(for: d)
        }
    }

    private var dateBinding: Binding<Date> {
        Binding(get: { todo.dueDate ?? cal.startOfDay(for: Date()) },
                set: { setDay($0) })
    }

    private var timeBinding: Binding<Date> {
        Binding(get: { todo.dueDate ?? Date() },
                set: { new in
                    let base = todo.dueDate ?? cal.startOfDay(for: Date())
                    let c = cal.dateComponents([.hour, .minute], from: new)
                    todo.dueDate = cal.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: base)
                })
    }

    private var hasTimeBinding: Binding<Bool> {
        Binding(get: { todo.hasTime },
                set: { on in
                    if todo.dueDate == nil { todo.dueDate = cal.startOfDay(for: Date()) }
                    todo.hasTime = on
                    if on, let d = todo.dueDate, cal.component(.hour, from: d) == 0, cal.component(.minute, from: d) == 0 {
                        todo.dueDate = cal.date(bySettingHour: 9, minute: 0, second: 0, of: d)
                    }
                })
    }

    private var dateCard: some View {
        VStack(spacing: 0) {
            HStack {
                Label("日期", systemImage: "calendar").foregroundStyle(.white)
                Spacer()
                if todo.dueDate != nil || showPicker {
                    DatePicker("", selection: dateBinding, displayedComponents: .date)
                        .labelsHidden()
                } else {
                    Button("設定") { showPicker = true; todo.dueDate = cal.startOfDay(for: Date()) }
                        .foregroundStyle(Color.orange)
                }
            }
            .padding(14)
            if todo.dueDate != nil {
                Divider().overlay(Color.white.opacity(0.08))
                HStack {
                    Label("時間", systemImage: "clock").foregroundStyle(.white)
                    Spacer()
                    if todo.hasTime {
                        DatePicker("", selection: timeBinding, displayedComponents: .hourAndMinute).labelsHidden()
                    }
                    Toggle("", isOn: hasTimeBinding).labelsHidden()
                }
                .padding(14)
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - 提醒、重複、清單、月曆

    private var reminderOptions: [(String, Int)] {
        [(todo.hasTime ? "準時" : "當天 9:00", 0), ("前 1 小時", -60), ("前一天", -1440), ("前 3 天", -4320)]
    }

    private func toggleOffset(_ off: Int) {
        var cur = todo.remindOffsets
        if let i = cur.firstIndex(of: off) { cur.remove(at: i) } else { cur.append(off) }
        todo.remindOffsets = cur.sorted()
    }

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Label("提醒", systemImage: "bell").foregroundStyle(.white)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(reminderOptions.enumerated()), id: \.offset) { _, opt in
                            let on = todo.remindOffsets.contains(opt.1)
                            Button { toggleOffset(opt.1) } label: {
                                Text(opt.0).font(.footnote.weight(.semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .foregroundStyle(on ? Color.black : .white)
                                    .background(on ? Color.orange : Theme.card2, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if todo.remindOffsets.isEmpty {
                    Text("沒選＝預設（前 3 天、前 1 天、當天）").font(.caption).foregroundStyle(Theme.tertiary)
                }
            }
            .padding(14)
            Divider().overlay(Color.white.opacity(0.08))
            repeatSection.padding(14)
            Divider().overlay(Color.white.opacity(0.08))
            Toggle(isOn: $todo.showInCalendar) {
                Label("放進月曆", systemImage: "calendar.badge.plus").foregroundStyle(.white)
            }
            .padding(14)
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var repeatSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("重複", systemImage: "repeat").foregroundStyle(.white)
                Spacer()
                Menu {
                    Button("不重複") { todo.rule = RepeatRule() }
                    Button("每天") { todo.rule = RepeatRule(kind: .daily) }
                    Button("每週") { todo.rule = RepeatRule(kind: .weekly, weekdays: [weekdayOfDue]) }
                    Button("平日") { todo.rule = RepeatRule(kind: .weekly, weekdays: [1, 2, 3, 4, 5]) }
                    Button("每月") { todo.rule = RepeatRule(kind: .monthly) }
                    Button("每年") { todo.rule = RepeatRule(kind: .yearly) }
                } label: {
                    HStack(spacing: 4) {
                        Text(todo.rule.label)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .foregroundStyle(Color.orange)
                }
            }
            if todo.rule.kind == .weekly {
                HStack(spacing: 6) {
                    ForEach(1...7, id: \.self) { n in
                        let on = todo.rule.weekdays.contains(n)
                        Button { toggleWeekday(n) } label: {
                            Text(["一", "二", "三", "四", "五", "六", "日"][n - 1])
                                .font(.footnote.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .foregroundStyle(on ? Color.black : .white)
                                .background(on ? Color.orange : Theme.card2, in: Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var weekdayOfDue: Int {
        let w = cal.component(.weekday, from: todo.dueDate ?? Date())
        return w == 1 ? 7 : w - 1
    }

    private func toggleWeekday(_ n: Int) {
        var days = todo.rule.weekdays
        if let i = days.firstIndex(of: n) {
            if days.count > 1 { days.remove(at: i) }
        } else {
            days.append(n)
        }
        todo.rule = RepeatRule(kind: .weekly, weekdays: days)
    }

    // MARK: - 子項目

    private var subtasksCard: some View {
        let subs = todo.subtasks
        let done = subs.filter { $0.done }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("子項目").font(.headline).foregroundStyle(.white)
                Spacer()
                if !subs.isEmpty { Text("\(done)/\(subs.count)").font(.subheadline).foregroundStyle(Theme.secondary) }
            }
            if !subs.isEmpty {
                ProgressView(value: Double(done), total: Double(subs.count)).tint(.green)
            }
            ForEach(subs) { s in
                HStack(spacing: 10) {
                    Button { updateSub(s.id) { $0.done.toggle() } } label: {
                        Image(systemName: s.done ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(s.done ? Color.green : Theme.secondary)
                    }
                    .buttonStyle(.plain)
                    Text(s.title)
                        .foregroundStyle(s.done ? Theme.tertiary : .white)
                        .strikethrough(s.done)
                    Spacer()
                    Button {
                        todo.subtasks = todo.subtasks.filter { $0.id != s.id }
                    } label: {
                        Image(systemName: "xmark").font(.caption).foregroundStyle(Theme.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "plus.circle").font(.title3).foregroundStyle(Color.orange)
                TextField("加一項", text: $newSubtask)
                    .submitLabel(.done)
                    .onSubmit(addSubtask)
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func updateSub(_ id: UUID, _ change: (inout TodoSubtask) -> Void) {
        var arr = todo.subtasks
        if let i = arr.firstIndex(where: { $0.id == id }) {
            change(&arr[i])
            todo.subtasks = arr
        }
    }

    private func addSubtask() {
        let t = newSubtask.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        todo.subtasks = todo.subtasks + [TodoSubtask(title: t)]
        newSubtask = ""
    }

    // MARK: - 連結

    @ViewBuilder
    private var linksCard: some View {
        let note = todo.sourceNoteID.flatMap { id in allNotes.first { $0.id == id } }
        let project = todo.projectID.flatMap { id in allProjects.first { $0.id == id } }
        if note != nil || project != nil {
            VStack(alignment: .leading, spacing: 0) {
                if let note {
                    Button { openedNote = note } label: {
                        linkRow(icon: "doc.text", title: "來源筆記", detail: note.headline)
                    }
                    .buttonStyle(.plain)
                }
                if note != nil && project != nil { Divider().overlay(Color.white.opacity(0.08)) }
                if let project {
                    Button { openedProject = project } label: {
                        linkRow(icon: "folder", title: "專案", detail: project.name)
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func linkRow(icon: String, title: String, detail: String) -> some View {
        HStack {
            Label(title, systemImage: icon).foregroundStyle(.white)
            Spacer()
            Text(detail).lineLimit(1).foregroundStyle(Theme.secondary)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.tertiary)
        }
        .padding(14)
        .contentShape(Rectangle())
    }

    // MARK: - 底部

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button {
                TodoOps.snooze(todo, in: context)
            } label: {
                Text("延到明天")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(.white)
                    .glass(Capsule())
            }
            Button {
                TodoOps.setDone(todo, !todo.isDone, in: context)
                if todo.isDone { dismiss() }
            } label: {
                Text(todo.isDone ? "取消完成" : "完成")
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(.black)
                    .background(Color.green, in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
    }
}
