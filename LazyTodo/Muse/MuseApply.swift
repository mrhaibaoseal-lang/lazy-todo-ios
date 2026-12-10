import Foundation
import SwiftData

/// 把 Muse 收件匣的一筆變成 App 裡真的東西，或修改已有的東西。
/// 每一筆都回傳「怎麼復原」（今日頁「Muse 剛幫你加了」卡片的復原鈕用）。
/// 名稱（清單、抽屜、專案、範本、套組）用「完全相同 → 不分大小寫相同 → 互相包含且只有一個候選」找，
/// 有好幾個相近的就不猜；待辦清單找不到就新建，其他找不到就不放。每筆的結果（掛到哪裡、找不到什麼）會回報給 Worker。
@MainActor
enum MuseApply {
    struct Outcome {
        var kind: String
        var title: String
        var undo: MuseUndo
        var targetID: UUID? = nil
    }

    /// 回報給 Worker 的一筆結果。status：ok／notFound／duplicate／invalid／unsupported
    struct Report: Codable, Equatable {
        var status: String
        var detail: String?
    }

    static let knownKinds: Set<String> = ["todo", "note", "checklist", "project", "expense", "template", "gear", "todolist", "drawer", "action"]
    static let knownActions: Set<String> = [
        "todo_complete", "todo_reopen", "todo_edit", "todo_delete", "note_append", "note_edit", "note_delete",
        "project_edit", "project_add_milestones", "milestone_done", "milestone_edit", "milestone_delete",
        "expense_edit", "expense_delete", "gear_edit",
    ]

    /// 套用一筆，並說明結果（成功時寫實際掛到哪個清單／抽屜／專案；失敗時寫原因）。
    static func applyReporting(_ item: MuseInboxItem, in context: ModelContext) -> (Outcome?, Report) {
        let o = apply(item, in: context)
        guard let o else {
            if !knownKinds.contains(item.kind) {
                return (nil, Report(status: "unsupported", detail: "這版 App 還不認得「\(item.kind)」，請使用者更新 App"))
            }
            if item.kind == "action" {
                if !knownActions.contains(item.action ?? "") {
                    return (nil, Report(status: "unsupported", detail: "這版 App 還不支援這個動作，請使用者更新 App"))
                }
                return (nil, Report(status: "notFound", detail: "找不到要改的對象（可能已經刪掉，或 id 不對）"))
            }
            switch item.kind {
            case "expense": return (nil, Report(status: "invalid", detail: "金額不對，沒有記"))
            case "gear", "todolist", "drawer":
                return (nil, Report(status: "duplicate", detail: "已經有同名的「\(item.title)」，沒有重複建立"))
            default: return (nil, Report(status: "invalid", detail: "標題是空的，沒有建立"))
            }
        }
        if ["gear", "todolist", "drawer"].contains(item.kind), !o.undo.canUndo {
            return (o, Report(status: "duplicate", detail: "已經有同名的「\(item.title)」，沒有重複建立"))
        }
        return (o, Report(status: "ok", detail: describe(item, o, in: context)))
    }

    /// 成功時的說明：實際放到哪個清單／抽屜／專案；有指定專案卻沒對上也寫出來。
    static func describe(_ item: MuseInboxItem, _ o: Outcome, in context: ModelContext) -> String? {
        var parts: [String] = []
        if case .deleteCreated(let refs) = o.undo, let first = refs.first {
            switch first.type {
            case .todo:
                if let t = MuseStore.todo(first.id, context) {
                    if let l = t.list?.name { parts.append("清單「\(l)」") }
                    if let pid = t.projectID, let p = MuseStore.project(pid, context) { parts.append("專案《\(p.name)》") }
                }
            case .note:
                if let n = MuseStore.note(first.id, context) {
                    if let d = n.drawer?.name { parts.append("抽屜「\(d)」") }
                    if let p = n.project?.name { parts.append("專案《\(p)》") }
                    if refs.contains(where: { $0.type == .todo }) { parts.append("另外建了待辦") }
                }
            case .expense:
                if let e = MuseStore.expense(first.id, context), let pid = e.projectID, let p = MuseStore.project(pid, context) {
                    parts.append("專案《\(p.name)》")
                }
            default: break
            }
        }
        var text = parts.isEmpty ? "" : "放在" + parts.joined(separator: "、")
        if let want = item.project?.trimmingCharacters(in: .whitespaces), !want.isEmpty,
           !parts.contains(where: { $0.hasPrefix("專案") }), item.kind != "action", item.kind != "project" {
            text += (text.isEmpty ? "" : "；") + "找不到專案「\(want)」（或有好幾個相近的），沒有掛上"
        }
        return text.isEmpty ? nil : text
    }

    @discardableResult
    static func apply(_ item: MuseInboxItem, in context: ModelContext) -> Outcome? {
        if item.kind == "action" { return perform(item, in: context) }
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let refs: [MuseRef]
        switch item.kind {
        case "todo": refs = makeTodo(item, title: title, in: context)
        case "note", "checklist": refs = makeNote(item, title: title, in: context)
        case "project": refs = makeProject(item, title: title, in: context)
        case "expense": refs = makeExpense(item, title: title, in: context)
        case "template": refs = makeTemplate(item, title: title, in: context)
        case "gear": refs = makeGear(item, title: title, in: context)
        case "todolist": refs = makeTodoList(item, title: title, in: context)
        case "drawer": refs = makeDrawer(item, title: title, in: context)
        default: return nil   // 新版 Worker 才有的種類：先略過（照樣 ack，不會卡住收件匣）
        }
        if item.kind == "expense" && refs.isEmpty { return nil }
        return Outcome(kind: item.kind, title: title, undo: refs.isEmpty ? .none : .deleteCreated(refs))
    }

    // MARK: - 名稱比對

    /// 完全相同 → 不分大小寫、前後空白相同 → 名稱互相包含但「只有一個」候選。好幾個相近的就不猜（回 nil），避免掛錯地方。
    static func match<T>(_ name: String?, in all: [T], name key: (T) -> String) -> T? {
        guard let n = name?.trimmingCharacters(in: .whitespaces), !n.isEmpty else { return nil }
        if let exact = all.first(where: { key($0) == n }) { return exact }
        let lower = n.lowercased()
        if let same = all.first(where: { key($0).trimmingCharacters(in: .whitespaces).lowercased() == lower }) { return same }
        let partial = all.filter {
            let k = key($0).trimmingCharacters(in: .whitespaces).lowercased()
            return !k.isEmpty && (k.contains(lower) || lower.contains(k))
        }
        return partial.count == 1 ? partial[0] : nil
    }

    static func project(named name: String?, in context: ModelContext) -> Project? {
        let all = (try? context.fetch(FetchDescriptor<Project>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
        return match(name, in: all) { $0.name }
    }

    // MARK: - 待辦

    private static func makeTodo(_ item: MuseInboxItem, title: String, in context: ModelContext) -> [MuseRef] {
        let due = MuseDate.parse(item.due)
        let todo = TodoItem(title: String(title.prefix(80)), dueDate: due?.date, hasTime: due?.hasTime ?? false)
        if let b = item.body?.trimmingCharacters(in: .whitespacesAndNewlines), !b.isEmpty { todo.notes = b }
        todo.isFlagged = item.flagged ?? false
        if let r = item.`repeat`, RepeatRule(raw: r).isRepeating { todo.rule = RepeatRule(raw: r) }
        if let subs = item.subtasks, !subs.isEmpty { todo.subtasks = subs.map { TodoSubtask(title: $0) } }
        todo.list = todoList(named: item.list, in: context)
        todo.projectID = project(named: item.project, in: context)?.id
        context.insert(todo)
        return [MuseRef(.todo, todo.id)]
    }

    static func todoList(named name: String?, in context: ModelContext) -> TodoList? {
        guard let n = name?.trimmingCharacters(in: .whitespaces), !n.isEmpty else { return nil }
        let lists = (try? context.fetch(FetchDescriptor<TodoList>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        if let l = match(n, in: lists, name: { $0.name }) { return l }
        let l = TodoList(name: String(n.prefix(30)), sortIndex: (lists.map(\.sortIndex).max() ?? -1) + 1)
        context.insert(l)
        return l
    }

    // MARK: - 筆記／清單

    /// 範本內容 → body 的 Markdown → items 勾選行。
    static func blocks(for item: MuseInboxItem, userTemplates: [UserTemplate]) -> [Block] {
        var blocks: [Block] = []
        if let t = template(named: item.template, userTemplates: userTemplates) { blocks += t.make() }
        if let body = item.body, !body.isEmpty { blocks += MarkdownBlocks.parse(body) }
        if let lines = item.items, !lines.isEmpty {
            blocks += lines.map { MarkdownBlocks.checklistLine($0) }
        }
        return blocks
    }

    static func template(named name: String?, userTemplates: [UserTemplate]) -> NoteTemplate? {
        guard let name, !name.isEmpty else { return nil }
        if let u = match(name, in: userTemplates, name: { $0.name }) {
            return NoteTemplate.resolve("u-\(u.id.uuidString)", user: userTemplates)
        }
        return match(name, in: NoteTemplate.all, name: { $0.name })
    }

    private static func makeNote(_ item: MuseInboxItem, title: String, in context: ModelContext) -> [MuseRef] {
        let userTemplates = (try? context.fetch(FetchDescriptor<UserTemplate>())) ?? []
        let blocks = Self.blocks(for: item, userTemplates: userTemplates)
        let note = Note(text: "")
        note.blocks = blocks
        note.text = [title, blocks.plainText].filter { !$0.isEmpty }.joined(separator: "\n")
        note.pinned = item.pinned ?? false
        context.insert(note)
        var refs = [MuseRef(.note, note.id)]

        let drawers = (try? context.fetch(FetchDescriptor<Drawer>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        note.drawer = match(item.drawer, in: drawers, name: { $0.name })
            ?? (item.kind == "checklist" && looksLikeShopping(blocks) ? drawers.with(.shopping) : nil)
            ?? DrawerGuesser.guess(text: note.text, url: nil, drawers: drawers)
        note.project = project(named: item.project, in: context)

        // 有日期：和「收進來」一樣，多建一件待辦連回這則筆記（makeTodo: false 就只記日期、不建待辦）
        if let due = MuseDate.parse(item.due) {
            note.dueDate = due.date
            note.convertedToTodo = true
        }
        if let due = MuseDate.parse(item.due), item.makeTodo != false {
            let todo = TodoItem(title: String(title.prefix(40)), dueDate: due.date, hasTime: due.hasTime)
            todo.sourceNoteID = note.id
            todo.projectID = note.project?.id
            context.insert(todo)
            refs.append(MuseRef(.todo, todo.id))
        }
        return refs
    }

    private static func looksLikeShopping(_ blocks: [Block]) -> Bool {
        blocks.contains { $0.type == .todo && $0.price != nil }
    }

    private static func makeTemplate(_ item: MuseInboxItem, title: String, in context: ModelContext) -> [MuseRef] {
        let userTemplates = (try? context.fetch(FetchDescriptor<UserTemplate>())) ?? []
        let blocks = Self.blocks(for: item, userTemplates: userTemplates).map { b -> Block in
            var c = b
            c.checked = false
            return c
        }
        let drawers = (try? context.fetch(FetchDescriptor<Drawer>())) ?? []
        let drawerName = match(item.drawer, in: drawers, name: { $0.name })?.name
        let t = UserTemplate(name: String(title.prefix(40)), summary: "來自 Muse", blocks: blocks, drawerName: drawerName)
        context.insert(t)
        return [MuseRef(.template, t.id)]
    }

    // MARK: - 專案

    private static func makeProject(_ item: MuseInboxItem, title: String, in context: ModelContext) -> [MuseRef] {
        let kind = ProjectKind(rawValue: item.projectKind ?? "") ?? .blank
        let p = Project(name: String(title.prefix(60)), kind: kind.rawValue, icon: kind.icon)
        p.startLabel = kind.startLabel
        p.deadlineLabel = kind.deadlineLabel
        p.startDate = MuseDate.parse(item.start)?.date
        p.deadline = MuseDate.parse(item.deadline)?.date
        if let b = item.budget, b > 0 { p.budget = Int(b.rounded()) }
        if let c = item.course {
            let all = (try? context.fetch(FetchDescriptor<Project>())) ?? []
            p.courseID = match(c, in: all.filter { $0.kind == .course }, name: { $0.name })?.id
        }
        context.insert(p)
        var refs = [MuseRef(.project, p.id)]
        refs += addMilestones(item.milestones ?? [], to: p, in: context)

        let drawers = (try? context.fetch(FetchDescriptor<Drawer>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        // A4：用範本建一則筆記放進專案
        let userTemplates = (try? context.fetch(FetchDescriptor<UserTemplate>())) ?? []
        if let t = template(named: item.template, userTemplates: userTemplates) {
            let n = ProjectOps.createNote(template: t, title: t.name, project: p, context: context, drawers: drawers)
            refs.append(MuseRef(.note, n.id))
        }
        // A4：從器材套組產生器材單
        if let kitName = item.gearKit,
           let kit = match(kitName, in: (try? context.fetch(FetchDescriptor<GearKit>())) ?? [], name: { $0.name }) {
            let items = (try? context.fetch(FetchDescriptor<GearItem>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
            let blocks = kit.itemIDs.compactMap { id in items.first { $0.id == id } }.map { GearOps.block(from: $0) }
            if !blocks.isEmpty {
                let n = Note(text: "")
                n.blocks = blocks
                n.text = ["器材單（\(kit.name)）", blocks.plainText].filter { !$0.isEmpty }.joined(separator: "\n")
                context.insert(n)
                n.project = p
                n.drawer = drawers.with(.film)
                refs.append(MuseRef(.note, n.id))
            }
        }
        return refs
    }

    @discardableResult
    static func addMilestones(_ specs: [MuseInboxItem.MilestoneSpec], to p: Project, in context: ModelContext) -> [MuseRef] {
        var refs: [MuseRef] = []
        for spec in specs {
            guard let d = MuseDate.parse(spec.date) else { continue }
            let t = spec.title.trimmingCharacters(in: .whitespaces)
            let m = Milestone(title: t.isEmpty ? "（未命名）" : t, date: d.date)
            m.hasTime = d.hasTime
            m.tentative = spec.tentative ?? false
            if let rule = ScheduleRules.match(m.title) {
                m.icon = rule.icon
                m.templateID = rule.templateID
            }
            context.insert(m)
            m.project = p
            refs.append(MuseRef(.milestone, m.id))
        }
        return refs
    }

    // MARK: - 花費

    private static func makeExpense(_ item: MuseInboxItem, title: String, in context: ModelContext) -> [MuseRef] {
        guard let a = item.amount, a > 0 else { return [] }
        let cat = ExpenseCategory(rawValue: item.category ?? "") ?? ExpenseCategory.guess(title) ?? .other
        let e = Expense(amount: Int(a.rounded()), title: String(title.prefix(60)), categoryKey: cat.rawValue,
                        date: MuseDate.parse(item.date)?.date ?? Date())
        e.memo = item.body ?? ""
        e.projectID = project(named: item.project, in: context)?.id
        context.insert(e)
        return [MuseRef(.expense, e.id)]
    }

    // MARK: - 器材／清單／抽屜

    private static func makeGear(_ item: MuseInboxItem, title: String, in context: ModelContext) -> [MuseRef] {
        let all = (try? context.fetch(FetchDescriptor<GearItem>())) ?? []
        if all.contains(where: { $0.name == title }) { return [] }   // 器材庫已經有同名的
        let g = GearItem(name: String(title.prefix(60)), group: item.group ?? "攝影")
        if let o = item.ownership, ["own", "borrow", "rent"].contains(o) {
            g.defaultOwnership = o
            g.owned = o == "own"
        }
        g.defaultLender = item.lender ?? ""
        g.rentPerDay = Int(item.rentPerDay ?? 0)
        g.deposit = Int(item.deposit ?? 0)
        g.sortIndex = (all.map(\.sortIndex).max() ?? -1) + 1
        context.insert(g)
        return [MuseRef(.gear, g.id)]
    }

    private static func makeTodoList(_ item: MuseInboxItem, title: String, in context: ModelContext) -> [MuseRef] {
        let lists = (try? context.fetch(FetchDescriptor<TodoList>())) ?? []
        if lists.contains(where: { $0.name == title }) { return [] }
        let color = DrawerColor(rawValue: item.color ?? "")?.rawValue ?? "blue"
        let l = TodoList(name: String(title.prefix(30)), colorKey: color, sortIndex: (lists.map(\.sortIndex).max() ?? -1) + 1)
        context.insert(l)
        return [MuseRef(.todolist, l.id)]
    }

    private static func makeDrawer(_ item: MuseInboxItem, title: String, in context: ModelContext) -> [MuseRef] {
        let drawers = (try? context.fetch(FetchDescriptor<Drawer>())) ?? []
        if drawers.contains(where: { $0.name == title }) { return [] }
        let color = DrawerColor(rawValue: item.color ?? "")?.rawValue ?? "blue"
        let d = Drawer(name: String(title.prefix(30)), icon: "emoji:bookmark_tabs", colorKey: color,
                       keywords: item.keywords ?? [], sortIndex: (drawers.map(\.sortIndex).max() ?? -1) + 1)
        context.insert(d)
        return [MuseRef(.drawer, d.id)]
    }

    // MARK: - 修改動作

    /// 欄位：nil＝不改；空字串＝清掉。
    private static func clearable(_ s: String?) -> String?? {
        guard let s else { return .none }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return .some(t.isEmpty ? nil : t)
    }

    /// 找不到對象（已經刪掉、id 打錯）就回 nil，照樣 ack。
    @discardableResult
    static func perform(_ item: MuseInboxItem, in context: ModelContext) -> Outcome? {
        guard let action = item.action, let tid = item.targetId.flatMap(UUID.init(uuidString:)) else { return nil }
        let label = item.label ?? action
        let newTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        func done(_ name: String, _ undo: MuseUndo) -> Outcome {
            Outcome(kind: "action", title: "\(label)：\(name)", undo: undo, targetID: tid)
        }

        switch action {
        case "todo_complete", "todo_reopen":
            guard let t = MuseStore.todo(tid, context), !t.isGone else { return nil }
            let before = TodoState(t)
            TodoOps.setDone(t, action == "todo_complete", in: context)
            return done(t.title, .restoreTodo(before))

        case "todo_edit":
            guard let t = MuseStore.todo(tid, context), !t.isGone else { return nil }
            let before = TodoState(t)
            if !newTitle.isEmpty { t.title = String(newTitle.prefix(80)) }
            if let due = clearable(item.due) {
                let d = MuseDate.parse(due)
                t.dueDate = d?.date
                t.hasTime = d?.hasTime ?? false
            }
            if let l = clearable(item.list) { t.list = todoList(named: l, in: context) }
            if let b = clearable(item.body) { t.notes = b ?? "" }
            if let r = clearable(item.`repeat`) { t.rule = r.map { RepeatRule(raw: $0) } ?? RepeatRule() }
            if let p = clearable(item.project) { t.projectID = project(named: p, in: context)?.id }
            if let subs = item.subtasks, !subs.isEmpty { t.subtasks += subs.map { TodoSubtask(title: $0) } }
            if let f = item.flagged { t.isFlagged = f }
            return done(t.title, .restoreTodo(before))

        case "todo_delete":
            guard let t = MuseStore.todo(tid, context), !t.isGone else { return nil }
            let before = TodoState(t)
            TodoOps.delete(t, in: context)
            return done(before.title, .recreateTodo(before))

        case "note_append", "note_edit":
            guard let n = MuseStore.note(tid, context), !n.isGone else { return nil }
            let before = NoteState(n)
            var blocks = n.blocksOrLegacy
            var title = n.headline
            if action == "note_append" {
                if let b = item.body, !b.isEmpty { blocks += MarkdownBlocks.parse(b) }
                blocks += (item.items ?? []).map { MarkdownBlocks.checklistLine($0) }
            } else {
                if !newTitle.isEmpty { title = newTitle }
                // 整篇換內容：AI 沒看到全文、或有圖片／分鏡等 Markdown 表達不出來的東西時不換（避免吃掉內容）
                if let b = item.body, !n.museRich, !n.museTruncated { blocks = MarkdownBlocks.parse(b) }
                if let d = clearable(item.drawer) {
                    let drawers = (try? context.fetch(FetchDescriptor<Drawer>())) ?? []
                    n.drawer = match(d, in: drawers, name: { $0.name })
                }
                if let p = clearable(item.project) { n.project = project(named: p, in: context) }
                if let due = clearable(item.due) { n.dueDate = MuseDate.parse(due)?.date }
                if let pin = item.pinned { n.pinned = pin }
                if let a = item.archived { n.archived = a }
            }
            if n.kindRaw != "pdf" {
                n.blocks = blocks
                n.text = [title, blocks.plainText].filter { !$0.isEmpty }.joined(separator: "\n")
            }
            n.updatedAt = Date()
            DraftBackup.clear(n.id)   // 編輯器的草稿救援別蓋回舊內容
            return done(title, .restoreNote(before))

        case "note_delete":
            guard let n = MuseStore.note(tid, context), !n.isGone else { return nil }
            let name = n.headline
            NoteTrash.trash([n], in: context)
            return done(name, .restoreTrashedNote(tid))

        case "project_edit":
            guard let p = MuseStore.project(tid, context) else { return nil }
            let before = ProjectState(p)
            if !newTitle.isEmpty { p.name = String(newTitle.prefix(60)) }
            if let s = clearable(item.start) { p.startDate = MuseDate.parse(s)?.date }
            if let d = clearable(item.deadline) { p.deadline = MuseDate.parse(d)?.date }
            if let f = item.finished { p.finished = f }
            // 課程設定：上課時段「1 09:10-12:00;3 13:10-15:00」、Gemini 筆記本網址、第 1 週
            if let slots = clearable(item.classSlots) { p.classSlots = ClassSchedule.encode(ClassSchedule.decode(slots ?? "")) }
            if let g = clearable(item.geminiURL) { p.geminiURL = g }
            if let t = clearable(item.termStart) { p.termStart = MuseDate.parse(t)?.date }
            return done(p.name, .restoreProject(before))

        case "project_add_milestones":
            guard let p = MuseStore.project(tid, context) else { return nil }
            let refs = addMilestones(item.milestones ?? [], to: p, in: context)
            return done(p.name, refs.isEmpty ? .none : .deleteCreated(refs))

        case "milestone_done", "milestone_edit", "milestone_delete":
            guard let m = MuseStore.milestone(tid, context), !m.isGone else { return nil }
            let before = MilestoneState(m)
            if action == "milestone_done" {
                m.done = item.done ?? true
                m.doneAt = m.done ? Date() : nil
                return done(before.title, .restoreMilestone(before))
            } else if action == "milestone_edit" {
                if !newTitle.isEmpty { m.title = String(newTitle.prefix(80)) }
                if let d = MuseDate.parse(item.date) { m.date = d.date; m.hasTime = d.hasTime }
                if let t = item.tentative { m.tentative = t }
                return done(before.title, .restoreMilestone(before))
            } else {
                context.delete(m)
                return done(before.title, .recreateMilestone(before))
            }

        case "expense_edit":
            guard let e = MuseStore.expense(tid, context), !e.isGone else { return nil }
            let before = ExpenseState(e)
            if !newTitle.isEmpty { e.title = String(newTitle.prefix(60)) }
            if let a = item.amount, a > 0 { e.amount = Int(a.rounded()) }
            if let c = item.category, let cat = ExpenseCategory(rawValue: c) { e.categoryKey = cat.rawValue }
            if let d = MuseDate.parse(item.date) { e.date = d.date }
            if let p = clearable(item.project) { e.projectID = project(named: p, in: context)?.id }
            if let m = clearable(item.body) { e.memo = m ?? "" }
            return done(e.title, .restoreExpense(before))

        case "expense_delete":
            guard let e = MuseStore.expense(tid, context), !e.isGone else { return nil }
            let before = ExpenseState(e)
            context.delete(e)
            return done(before.title, .recreateExpense(before))

        case "gear_edit":
            guard let g = MuseStore.gear(tid, context), !g.isGone else { return nil }
            let before = GearState(g)
            if !newTitle.isEmpty { g.name = String(newTitle.prefix(60)) }
            if let gr = clearable(item.group), let v = gr { g.group = v }
            if let o = item.ownership, ["own", "borrow", "rent"].contains(o) { g.defaultOwnership = o; g.owned = o == "own" }
            if let l = clearable(item.lender) { g.defaultLender = l ?? "" }
            if let r = item.rentPerDay, r >= 0 { g.rentPerDay = Int(r.rounded()) }
            if let d = item.deposit, d >= 0 { g.deposit = Int(d.rounded()) }
            return done(g.name, .restoreGear(before))

        default:
            return nil
        }
    }
}
