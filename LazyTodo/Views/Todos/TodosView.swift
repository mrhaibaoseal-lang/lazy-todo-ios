import SwiftUI
import SwiftData

/// 待辦頁 T1：總覽四格、清單膠囊、依日期分段、底部輸入條。
struct TodosView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \TodoItem.createdAt) private var todos: [TodoItem]
    @Query(sort: \TodoList.sortIndex) private var lists: [TodoList]

    enum Tile: String, CaseIterable, Identifiable {
        case today = "今天", scheduled = "排程", flagged = "重要", noDate = "沒日期"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .today: return "sun.max.fill"
            case .scheduled: return "calendar"
            case .flagged: return "star.fill"
            case .noDate: return "tray.fill"
            }
        }
        var color: Color {
            switch self {
            case .today: return .blue
            case .scheduled: return .red
            case .flagged: return .orange
            case .noDate: return Color(white: 0.6)
            }
        }
    }

    enum SortMode: String, CaseIterable, Identifiable {
        case time = "依時間", created = "依建立順序", flagged = "重要優先", manual = "手動（按住拖曳）"
        var id: String { rawValue }
    }

    @State private var tile: Tile?
    @State private var selectedList: TodoList?
    @State private var showDone = false
    @AppStorage("lazytodo.todoSort") private var sortMode: SortMode = .time
    @State private var search = ""
    @State private var input = ""
    @State private var splitCard: TodayView.SplitCard?
    @State private var thinking = false
    @State private var detail: TodoItem?
    @State private var showNewList = false
    @State private var editingList: TodoList?
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var confirmBulkDelete = false
    @FocusState private var inputFocused: Bool

    private var cal: Calendar { Calendar.current }
    private var startToday: Date { cal.startOfDay(for: Date()) }

    // MARK: - 資料

    private var scoped: [TodoItem] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let base = q.isEmpty ? todos : todos.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.notes.localizedCaseInsensitiveContains(q)
        }
        guard let l = selectedList else { return base }
        return base.filter { $0.list?.id == l.id }
    }

    private var open: [TodoItem] { scoped.filter { !$0.isDone } }

    private func matches(_ t: TodoItem, _ tile: Tile) -> Bool {
        switch tile {
        case .today:
            guard let d = t.dueDate else { return false }
            return d < cal.date(byAdding: .day, value: 1, to: startToday)!
        case .scheduled: return t.dueDate != nil
        case .flagged: return t.isFlagged
        case .noDate: return t.dueDate == nil
        }
    }

    private var filtered: [TodoItem] {
        guard let tile else { return open }
        return open.filter { matches($0, tile) }
    }

    private func sorted(_ items: [TodoItem]) -> [TodoItem] {
        switch sortMode {
        case .time:
            return items.sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
        case .created:
            return items.sorted { $0.createdAt < $1.createdAt }
        case .flagged:
            return items.sorted {
                if $0.isFlagged != $1.isFlagged { return $0.isFlagged }
                return ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture)
            }
        case .manual:
            return items.sorted { ($0.sortIndex, $0.createdAt) < ($1.sortIndex, $1.createdAt) }
        }
    }

    private func moveHandler(_ items: [TodoItem]) -> (IndexSet, Int) -> Void {
        { from, to in move(items, from: from, to: to) }
    }

    /// 手動排序：拖完把這一組重新編號。
    private func move(_ items: [TodoItem], from: IndexSet, to: Int) {
        var arr = items
        arr.move(fromOffsets: from, toOffset: to)
        for (i, t) in arr.enumerated() { t.sortIndex = i }
        try? context.save()
    }

    private struct TodoGroup: Identifiable {
        let id: String
        let title: String
        let color: Color
        let items: [TodoItem]
        var isOverdue = false
        var showDate = false
    }

    private var groups: [TodoGroup] {
        let tomorrow = cal.date(byAdding: .day, value: 1, to: startToday)!
        let dayAfter = cal.date(byAdding: .day, value: 2, to: startToday)!
        let items = filtered
        func pick(_ f: (Date) -> Bool) -> [TodoItem] {
            sorted(items.filter { $0.dueDate.map(f) ?? false })
        }
        var result: [TodoGroup] = []
        let overdue = pick { $0 < startToday }
        if !overdue.isEmpty { result.append(TodoGroup(id: "overdue", title: "過期", color: .red, items: overdue, isOverdue: true, showDate: true)) }
        let today = pick { $0 >= startToday && $0 < tomorrow }
        if !today.isEmpty { result.append(TodoGroup(id: "today", title: "今天", color: .white, items: today)) }
        let tmr = pick { $0 >= tomorrow && $0 < dayAfter }
        if !tmr.isEmpty { result.append(TodoGroup(id: "tomorrow", title: "明天", color: .white, items: tmr)) }
        let later = pick { $0 >= dayAfter }
        if !later.isEmpty { result.append(TodoGroup(id: "later", title: "之後", color: .white, items: later, showDate: true)) }
        let none = sorted(items.filter { $0.dueDate == nil })
        if !none.isEmpty { result.append(TodoGroup(id: "none", title: "沒有日期", color: .white, items: none)) }
        return result
    }

    private var doneItems: [TodoItem] {
        scoped.filter { $0.isDone }.sorted { ($0.doneAt ?? .distantPast) > ($1.doneAt ?? .distantPast) }
    }

    private func count(_ tile: Tile) -> Int { open.filter { matches($0, tile) }.count }

    // MARK: - 畫面

    var body: some View {
        NavigationStack {
            List {
                Section {
                    header
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary)
                        TextField("搜尋待辦", text: $search)
                        if !search.isEmpty {
                            Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.tertiary) }
                                .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    tiles
                    listPills
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 6, leading: 18, bottom: 6, trailing: 18))

                ForEach(groups) { g in
                    Section {
                        ForEach(g.items) { t in
                            row(t, showDate: g.showDate)
                        }
                        .onMove(perform: sortMode == .manual && !selecting ? moveHandler(g.items) : nil)
                    } header: {
                        HStack {
                            Text(g.title).font(.headline).foregroundStyle(g.color)
                            Text("\(g.items.count)").font(.subheadline).foregroundStyle(Theme.tertiary)
                            Spacer()
                            if g.isOverdue {
                                Button("全部移到今天") { TodoOps.moveToToday(g.items, in: context) }
                                    .font(.footnote.weight(.semibold))
                            }
                        }
                        .textCase(nil)
                    }
                    .listRowBackground(Theme.card)
                    .listRowSeparatorTint(Color.white.opacity(0.08))
                }

                if groups.isEmpty { emptyState }

                if !doneItems.isEmpty {
                    Section {
                        Button {
                            withAnimation { showDone.toggle() }
                        } label: {
                            HStack {
                                Text("已完成 \(doneItems.count) 件").foregroundStyle(Theme.secondary)
                                Spacer()
                                Image(systemName: showDone ? "chevron.up" : "chevron.down").foregroundStyle(Theme.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        if showDone {
                            ForEach(doneItems.prefix(50)) { t in row(t, showDate: true) }
                        }
                    }
                    .listRowBackground(Theme.card)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { if selecting { selectionBar } else { inputBar } }
            .confirmationDialog("刪除 \(selected.count) 件待辦？", isPresented: $confirmBulkDelete, titleVisibility: .visible) {
                Button("刪除", role: .destructive) {
                    TodoOps.delete(todos.filter { selected.contains($0.id) }, in: context)
                    endSelecting()
                }
            }
            .sheet(item: $detail) { TodoDetailSheet(todo: $0) }
            .sheet(item: $splitCard) { card in
                SmartSplitSheet(original: card.original, drafts: card.drafts) { result in
                    if result == nil { makeTodos([card.original]) }
                }
            }
            .sheet(isPresented: $showNewList) { TodoListEditSheet(list: nil) }
            .sheet(item: $editingList) { TodoListEditSheet(list: $0) }
        }
    }

    private func row(_ t: TodoItem, showDate: Bool) -> some View {
        HStack(spacing: 10) {
            if selecting {
                Image(systemName: selected.contains(t.id) ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected.contains(t.id) ? Color.orange : Theme.tertiary)
            }
            TodoRow(todo: t, showDate: showDate) {
                withAnimation { TodoOps.setDone(t, !t.isDone, in: context) }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if selecting {
                if selected.contains(t.id) { selected.remove(t.id) } else { selected.insert(t.id) }
            } else {
                detail = t
            }
        }
        .contextMenu {
            Button { detail = t } label: { Label("編輯", systemImage: "pencil") }
            Button { withAnimation { TodoOps.setDone(t, !t.isDone, in: context) } } label: {
                Label(t.isDone ? "取消完成" : "完成", systemImage: "checkmark.circle")
            }
            if !t.isDone {
                Button { withAnimation { TodoOps.snooze(t, in: context) } } label: { Label("延一天", systemImage: "arrow.turn.down.right") }
            }
            Button { selecting = true; selected = [t.id] } label: { Label("選取多個", systemImage: "checkmark.circle.badge.plus") }
            Button(role: .destructive) { withAnimation { TodoOps.delete(t, in: context) } } label: { Label("刪除", systemImage: "trash") }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                withAnimation { TodoOps.setDone(t, !t.isDone, in: context) }
            } label: { Label(t.isDone ? "取消完成" : "完成", systemImage: "checkmark") }
                .tint(.green)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                withAnimation { TodoOps.delete(t, in: context, after: 0) }
            } label: { Label("刪除", systemImage: "trash") }
            if !t.isDone {
                Button {
                    withAnimation { TodoOps.snooze(t, in: context) }
                } label: { Label("延一天", systemImage: "arrow.turn.down.right") }
                    .tint(.orange)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("還有 \(open.count) 件沒做完")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.secondary)
                Text("待辦")
                    .font(.system(size: 38, weight: .bold))
                    .foregroundStyle(.white)
            }
            Spacer()
            Button(selecting ? "完成" : "選取") {
                if selecting { endSelecting() } else { selecting = true }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.orange)
            .frame(height: 40)
            Menu {
                Picker("排序", selection: $sortMode) {
                    ForEach(SortMode.allCases) { Text($0.rawValue).tag($0) }
                }
                Toggle("顯示已完成", isOn: $showDone)
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 40, height: 40)
                    .glass(Circle())
            }
        }
        .padding(.top, 8)
    }

    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(Tile.allCases) { t in
                Button {
                    withAnimation { tile = (tile == t) ? nil : t }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Image(systemName: t.icon).font(.title3).foregroundStyle(t.color)
                            Text(t.rawValue).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                        }
                        Spacer()
                        Text("\(count(t))").font(.system(size: 28, weight: .bold)).foregroundStyle(.white)
                    }
                    .padding(12)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(tile == t ? t.color : .clear, lineWidth: 2)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var listPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                pill(title: "全部", color: nil, selected: selectedList == nil) { selectedList = nil }
                ForEach(lists) { l in
                    pill(title: l.name, color: DrawerColor.color(for: l.colorKey), selected: selectedList?.id == l.id) {
                        selectedList = l
                    }
                    .contextMenu {
                        Button { editingList = l } label: { Label("改名稱與顏色", systemImage: "pencil") }
                        Button(role: .destructive) {
                            if selectedList?.id == l.id { selectedList = nil }
                            let ctx = context
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                guard !l.isGone else { return }
                                ctx.delete(l)
                                try? ctx.save()
                            }
                        } label: { Label("刪除清單（待辦保留）", systemImage: "trash") }
                    }
                }
                Button { showNewList = true } label: {
                    Label("清單", systemImage: "plus")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .foregroundStyle(Theme.secondary)
                        .overlay(Capsule().stroke(Color.white.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [3])))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func pill(title: String, color: Color?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) }
                Text(title).font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .foregroundStyle(selected ? Color.black : .white)
            .background(selected ? Color.white : Theme.card, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        Section {
            HStack(spacing: 14) {
                IconView(ref: IconRef.emoji("couch"), size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text("沒有待辦，可以耍廢").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    Text("在下面輸入「每週一 9點交週報 #學校 !」").font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
            .padding(.vertical, 6)
        }
        .listRowBackground(Theme.card)
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            if thinking {
                ProgressView().controlSize(.small)
            } else if AIFeature.voice.isOn {
                MicButton(liveText: $input) { t in
                    input = t
                    inputFocused = true
                }
            }
            // 可以一次貼上多行：每一行建一件待辦
            TextField("每週一 9點交週報 #學校 !（可貼多行）", text: $input, axis: .vertical)
                .lineLimit(1...5)
                .focused($inputFocused)
                .submitLabel(.send)
                .onChange(of: input) { old, new in
                    // 按 Return（最後多了一個換行）就送出
                    if new.hasSuffix("\n"), new.count == old.count + 1 { submit() }
                }
                .padding(.leading, 6)
                .accessibilityIdentifier("todos.input")
            Button(action: submit) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(input.trimmingCharacters(in: .whitespaces).isEmpty ? Theme.tertiary : Color.orange)
            }
            .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            .accessibilityIdentifier("todos.send")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glass(Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private func submit() {
        let lines = input.components(separatedBy: .newlines)
            .map { cleanLine($0) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { input = ""; return }
        input = ""
        // B1：只有一行、看起來有好幾件事 → 問本機 AI 拆開
        if lines.count == 1, SmartSplit.needsModel(lines[0]), let engine = LocalAI.engine(for: .smartInput) {
            let text = lines[0]
            thinking = true
            Task {
                let items = (try? await engine.splitInput(text)) ?? []
                var drafts = SmartSplit.resolve(items)
                thinking = false
                if drafts.count >= 2 {
                    if let l = selectedList {
                        for i in drafts.indices where drafts[i].listName == nil { drafts[i].listName = l.name }
                    }
                    splitCard = TodayView.SplitCard(original: text, drafts: drafts)
                } else {
                    makeTodos([text])
                }
            }
            return
        }
        makeTodos(lines)
    }

    private func makeTodos(_ lines: [String]) {
        var made = 0
        for line in lines where TodoInput.makeTodo(from: line, in: context, defaultList: selectedList) != nil { made += 1 }
        if made > 0 {
            try? context.save()
            WidgetSync.refresh(context)
            Task { await ReviewScheduler.reschedule(context) }
        }
    }

    /// 去掉貼上清單常見的開頭符號（- • ☐ 1. 等）。
    private func cleanLine(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        for p in ["- ", "* ", "• ", "・", "☐ ", "☐", "□ ", "[ ] ", "[] "] where t.hasPrefix(p) { t.removeFirst(p.count) }
        if let r = t.range(of: #"^\d{1,2}[.、)]\s*"#, options: .regularExpression) { t.removeSubrange(r) }
        return t.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - 多選

    private func endSelecting() {
        selecting = false
        selected = []
    }

    private func bulk(_ f: (TodoItem) -> Void) {
        let items = todos.filter { selected.contains($0.id) }
        withAnimation { items.forEach(f) }
        try? context.save()
        WidgetSync.refresh(context)
    }

    private var selectionBar: some View {
        HStack(spacing: 4) {
            Text("已選 \(selected.count)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                .padding(.leading, 10)
            Spacer()
            Button { bulk { TodoOps.setDone($0, true, in: context) }; endSelecting() } label: { barIcon("checkmark.circle") }
            Button { TodoOps.moveToToday(todos.filter { selected.contains($0.id) }, in: context); endSelecting() } label: { barIcon("sun.max") }
            Menu {
                ForEach(lists) { l in
                    Button(l.name) { bulk { $0.list = l }; endSelecting() }
                }
                Button("不放清單") { bulk { $0.list = nil }; endSelecting() }
            } label: { barIcon("folder") }
            Button { confirmBulkDelete = true } label: { barIcon("trash", color: .red) }
        }
        .disabled(selected.isEmpty)
        .padding(.horizontal, 8)
        .frame(height: 52)
        .glass(Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private func barIcon(_ name: String, color: Color = .white) -> some View {
        Image(systemName: name).font(.system(size: 18, weight: .medium)).foregroundStyle(color).frame(width: 48, height: 44)
    }
}

/// 新增／改清單：名稱＋顏色。
struct TodoListEditSheet: View {
    let list: TodoList?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TodoList.sortIndex) private var lists: [TodoList]
    @State private var name = ""
    @State private var colorKey = "blue"

    var body: some View {
        NavigationStack {
            Form {
                Section("名稱") { TextField("例如：學校", text: $name) }
                Section("顏色") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 14) {
                        ForEach(DrawerColor.allCases, id: \.rawValue) { c in
                            Button { colorKey = c.rawValue } label: {
                                Circle().fill(c.color).frame(width: 34, height: 34)
                                    .overlay(Circle().stroke(Color.white, lineWidth: colorKey == c.rawValue ? 3 : 0))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .navigationTitle(list == nil ? "新增清單" : "編輯清單")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("儲存") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if let list { name = list.name; colorKey = list.colorKey }
            }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        if let list {
            list.name = n
            list.colorKey = colorKey
        } else {
            context.insert(TodoList(name: n, colorKey: colorKey, sortIndex: (lists.map { $0.sortIndex }.max() ?? -1) + 1))
        }
        try? context.save()
        dismiss()
    }
}
