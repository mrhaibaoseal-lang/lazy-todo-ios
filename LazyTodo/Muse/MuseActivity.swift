import Foundation
import SwiftData

/// Muse 建立的東西（復原＝刪掉）。
struct MuseRef: Codable, Equatable {
    enum Kind: String, Codable { case todo, note, project, milestone, expense, template, gear, todolist, drawer }
    var type: Kind
    var id: UUID
    init(_ type: Kind, _ id: UUID) { self.type = type; self.id = id }
}

struct TodoState: Codable, Equatable {
    var id: UUID
    var title: String
    var dueDate: Date?
    var hasTime: Bool
    var isDone: Bool
    var doneAt: Date?
    var listID: UUID?
    var notes: String
    var isFlagged: Bool
    var repeatRule: String
    var subtasksData: Data?
    var projectID: UUID?
    var sourceNoteID: UUID?
    var createdAt: Date

    @MainActor
    init(_ t: TodoItem) {
        id = t.id; title = t.title; dueDate = t.dueDate; hasTime = t.hasTime; isDone = t.isDone; doneAt = t.doneAt
        listID = t.list?.id; notes = t.notes; isFlagged = t.isFlagged; repeatRule = t.repeatRule
        subtasksData = t.subtasksData; projectID = t.projectID; sourceNoteID = t.sourceNoteID; createdAt = t.createdAt
    }

    @MainActor
    func write(to t: TodoItem, in context: ModelContext) {
        t.title = title; t.dueDate = dueDate; t.hasTime = hasTime; t.isDone = isDone; t.doneAt = doneAt
        t.notes = notes; t.isFlagged = isFlagged; t.repeatRule = repeatRule; t.subtasksData = subtasksData
        t.projectID = projectID; t.sourceNoteID = sourceNoteID
        t.list = listID.flatMap { MuseStore.todoList($0, context) }
    }
}

struct NoteState: Codable, Equatable {
    var text: String
    var blocksData: Data?
    var drawerID: UUID?
    var projectID: UUID?
    var dueDate: Date?
    var pinned: Bool
    var archived: Bool

    @MainActor
    init(_ n: Note) {
        text = n.text; blocksData = n.blocksData; drawerID = n.drawer?.id; projectID = n.project?.id
        dueDate = n.dueDate; pinned = n.pinned; archived = n.archived
    }
}

struct ProjectState: Codable, Equatable {
    var name: String
    var startDate: Date?
    var deadline: Date?
    var finished: Bool

    @MainActor
    init(_ p: Project) { name = p.name; startDate = p.startDate; deadline = p.deadline; finished = p.finished }
}

struct MilestoneState: Codable, Equatable {
    var id: UUID
    var title: String
    var date: Date
    var hasTime: Bool
    var tentative: Bool
    var done: Bool
    var doneAt: Date?
    var icon: String
    var templateID: String?
    var projectID: UUID?

    @MainActor
    init(_ m: Milestone) {
        id = m.id; title = m.title; date = m.date; hasTime = m.hasTime; tentative = m.tentative
        done = m.done; doneAt = m.doneAt; icon = m.icon; templateID = m.templateID; projectID = m.project?.id
    }
}

/// 一筆 Muse 動作要怎麼復原。
enum MuseUndo: Codable {
    case none
    case deleteCreated([MuseRef])
    case restoreTodo(TodoState)
    case recreateTodo(TodoState)
    case restoreNote(NoteState)          // 需要對應的 note id：放在 MuseRecord.targetID
    case restoreTrashedNote(UUID)
    case restoreProject(ProjectState)    // 同上
    case restoreMilestone(MilestoneState)
    case recreateMilestone(MilestoneState)

    var canUndo: Bool { if case .none = self { return false }; return true }
}

/// 用 id 找資料。
@MainActor
enum MuseStore {
    private static func one<T: PersistentModel>(_ pred: Predicate<T>, _ c: ModelContext) -> T? {
        var d = FetchDescriptor<T>(predicate: pred)
        d.fetchLimit = 1
        return (try? c.fetch(d))?.first
    }
    static func todo(_ id: UUID, _ c: ModelContext) -> TodoItem? { one(#Predicate<TodoItem> { $0.id == id }, c) }
    static func note(_ id: UUID, _ c: ModelContext) -> Note? { one(#Predicate<Note> { $0.id == id }, c) }
    static func project(_ id: UUID, _ c: ModelContext) -> Project? { one(#Predicate<Project> { $0.id == id }, c) }
    static func milestone(_ id: UUID, _ c: ModelContext) -> Milestone? { one(#Predicate<Milestone> { $0.id == id }, c) }
    static func todoList(_ id: UUID, _ c: ModelContext) -> TodoList? { one(#Predicate<TodoList> { $0.id == id }, c) }
    static func drawer(_ id: UUID, _ c: ModelContext) -> Drawer? { one(#Predicate<Drawer> { $0.id == id }, c) }
    static func expense(_ id: UUID, _ c: ModelContext) -> Expense? { one(#Predicate<Expense> { $0.id == id }, c) }
    static func template(_ id: UUID, _ c: ModelContext) -> UserTemplate? { one(#Predicate<UserTemplate> { $0.id == id }, c) }
    static func gear(_ id: UUID, _ c: ModelContext) -> GearItem? { one(#Predicate<GearItem> { $0.id == id }, c) }
}

/// 今日頁「Muse 剛幫你加了 N 件」卡片的一行。
struct MuseRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var at = Date()
    var kind: String
    var line: String
    var targetID: UUID?
    var undo: MuseUndo
    var undone = false

    static func == (a: MuseRecord, b: MuseRecord) -> Bool { a.id == b.id && a.undone == b.undone }
}

/// 最近 24 小時 Muse 做了什麼（存在這支手機的 UserDefaults），以及復原。
@MainActor
enum MuseActivity {
    static let keepSeconds: TimeInterval = 24 * 3600
    private static let key = "lazytodo.muse.activity"
    private static let dismissedKey = "lazytodo.muse.activityDismissedAt"

    static func load(now: Date = Date()) -> [MuseRecord] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let all = try? JSONDecoder().decode([MuseRecord].self, from: d) else { return [] }
        return all.filter { now.timeIntervalSince($0.at) < keepSeconds }
    }

    static func save(_ records: [MuseRecord]) {
        let kept = records.filter { Date().timeIntervalSince($0.at) < keepSeconds }.suffix(200)
        UserDefaults.standard.set(try? JSONEncoder().encode(Array(kept)), forKey: key)
    }

    static func append(_ new: [MuseRecord]) {
        guard !new.isEmpty else { return }
        save(load() + new)
    }

    /// 卡片要顯示的：24 小時內、還沒復原、在「收起」之後才進來的。
    static func visible(now: Date = Date()) -> [MuseRecord] {
        let dismissed = UserDefaults.standard.object(forKey: dismissedKey) as? Date ?? .distantPast
        return load(now: now).filter { !$0.undone && $0.at > dismissed }
    }

    static func dismissAll() {
        UserDefaults.standard.set(Date(), forKey: dismissedKey)
    }

    static func record(_ o: MuseApply.Outcome) -> MuseRecord {
        let line = o.kind == "action" ? o.title : "\(MuseSync.kindName(o.kind))：\(o.title)"
        return MuseRecord(kind: o.kind, line: line, targetID: o.targetID, undo: o.undo)
    }

    /// 復原一筆。成功回傳 true。
    @discardableResult
    static func undo(_ r: MuseRecord, in context: ModelContext) -> Bool {
        let ok = perform(r.undo, targetID: r.targetID, in: context)
        if ok {
            var all = load()
            if let i = all.firstIndex(where: { $0.id == r.id }) { all[i].undone = true }
            save(all)
            try? context.save()
            WidgetSync.refresh(context)
            Task { await ReviewScheduler.reschedule(context) }
        }
        return ok
    }

    static func perform(_ undo: MuseUndo, targetID: UUID?, in c: ModelContext) -> Bool {
        switch undo {
        case .none:
            return false
        case .deleteCreated(let refs):
            // 先刪里程碑和待辦，再刪專案和筆記
            for ref in refs.reversed() { delete(ref, in: c) }
            return true
        case .restoreTodo(let s):
            guard let t = MuseStore.todo(s.id, c), !t.isGone else { return false }
            s.write(to: t, in: c)
            return true
        case .recreateTodo(let s):
            if MuseStore.todo(s.id, c) != nil { return false }
            let t = TodoItem(title: s.title)
            t.id = s.id
            t.createdAt = s.createdAt
            c.insert(t)
            s.write(to: t, in: c)
            return true
        case .restoreNote(let s):
            guard let id = targetID, let n = MuseStore.note(id, c), !n.isGone else { return false }
            n.text = s.text; n.blocksData = s.blocksData; n.dueDate = s.dueDate; n.pinned = s.pinned; n.archived = s.archived
            n.drawer = s.drawerID.flatMap { MuseStore.drawer($0, c) }
            n.project = s.projectID.flatMap { MuseStore.project($0, c) }
            n.updatedAt = Date()
            DraftBackup.clear(id)
            return true
        case .restoreTrashedNote(let id):
            guard let e = NoteTrash.entries().first(where: { $0.id == id }) else { return false }
            NoteTrash.restore(e, in: c)
            return true
        case .restoreProject(let s):
            guard let id = targetID, let p = MuseStore.project(id, c) else { return false }
            p.name = s.name; p.startDate = s.startDate; p.deadline = s.deadline; p.finished = s.finished
            return true
        case .restoreMilestone(let s):
            guard let m = MuseStore.milestone(s.id, c), !m.isGone else { return false }
            m.title = s.title; m.date = s.date; m.hasTime = s.hasTime; m.tentative = s.tentative
            m.done = s.done; m.doneAt = s.doneAt
            return true
        case .recreateMilestone(let s):
            guard let pid = s.projectID, let p = MuseStore.project(pid, c), MuseStore.milestone(s.id, c) == nil else { return false }
            let m = Milestone(title: s.title, date: s.date)
            m.id = s.id
            m.hasTime = s.hasTime; m.tentative = s.tentative; m.done = s.done; m.doneAt = s.doneAt
            m.icon = s.icon; m.templateID = s.templateID
            c.insert(m)
            m.project = p
            return true
        }
    }

    private static func delete(_ ref: MuseRef, in c: ModelContext) {
        switch ref.type {
        case .todo: if let t = MuseStore.todo(ref.id, c), !t.isGone { c.delete(t) }
        case .note: if let n = MuseStore.note(ref.id, c), !n.isGone { NoteTrash.trash([n], in: c) }
        case .project: if let p = MuseStore.project(ref.id, c), !p.isGone { c.delete(p) }
        case .milestone: if let m = MuseStore.milestone(ref.id, c), !m.isGone { c.delete(m) }
        case .expense: if let e = MuseStore.expense(ref.id, c), !e.isGone { c.delete(e) }
        case .template: if let t = MuseStore.template(ref.id, c), !t.isGone { c.delete(t) }
        case .gear: if let g = MuseStore.gear(ref.id, c), !g.isGone { c.delete(g) }
        case .todolist: if let l = MuseStore.todoList(ref.id, c), !l.isGone { c.delete(l) }
        case .drawer: if let d = MuseStore.drawer(ref.id, c), !d.isGone { c.delete(d) }
        }
    }
}
