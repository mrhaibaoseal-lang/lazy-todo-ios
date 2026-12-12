import Foundation
import SwiftData

/// 上傳給 Worker 的快照：Muse 用來知道使用者已經有什麼（避免重複、用對名稱），
/// 每一項都帶 id，Muse 要改東西時（lazytodo_change）用這個 id 指定對象。
struct MuseSnapshot: Codable {
    struct Todo: Codable {
        var id: String
        var title: String
        var due: String?
        var list: String?
        var flagged: Bool?
        var notes: String?
        var repeatRule: String?
        var subtasks: [String]?
        var project: String?
        var doneAt: String?
    }
    struct NoteInfo: Codable {
        var id: String
        var title: String
        var drawer: String?
        var project: String?
        var updated: String
        var excerpt: String
        var pinned: Bool?
        var due: String?
        /// 全文比 excerpt 長（AI 沒看到全部）
        var truncated: Bool = false
        /// 有圖片、分鏡等 Markdown 表達不出來的東西
        var rich: Bool = false
        /// 裡面有什麼（例：「分鏡 12 格、照片 3 張」）；要看全部用 lazytodo_read_note
        var blocks: String? = nil
    }
    /// 還在等使用者按確認的 AI 修改（讓 AI 知道不要重送）
    struct ConfirmRow: Codable {
        var label: String
        var name: String
        var reason: String
        var from: String
    }
    struct MilestoneInfo: Codable {
        var id: String
        var title: String
        var date: String
        var done: Bool
        var tentative: Bool?
    }
    struct ProjectInfo: Codable {
        var id: String
        var name: String
        var kind: String
        var start: String?
        var deadline: String?
        var finished: Bool
        var milestones: [MilestoneInfo]
        var budget: Int?
        var spent: Int?
        var course: String?
        // 課程專案才有：上課時段（「1 09:10-12:00;3 13:10-15:00」，1＝週一）、Gemini 筆記本、第 1 週的日期
        var classSlots: String?
        var geminiURL: String?
        var termStart: String?
    }
    /// 收起來的筆記（只有標題），Muse 可以用 note_edit archived:false 拿出來。
    struct ArchivedNote: Codable {
        var id: String
        var title: String
        var drawer: String?
        var updated: String
    }
    /// 未來 30 天要做／要交的（A2）。type：todo／milestone／deadline／start
    struct UpcomingRow: Codable {
        var type: String
        var id: String
        var title: String
        var date: String
        var project: String?
        var list: String?
    }
    struct ExpenseInfo: Codable {
        var id: String
        var title: String
        var amount: Int
        var category: String
        var date: String
        var project: String?
    }
    struct GearInfoRow: Codable {
        var id: String
        var name: String
        var group: String
        var ownership: String
    }

    var generatedAt: String
    var today: String
    var courses: [String]
    var gearKits: [String]
    var monthRemaining: Int?
    var upcoming: [UpcomingRow]
    var lists: [String]
    var drawers: [String]
    /// 「草稿」用途的抽屜現在叫什麼（使用者可能改名；摘要算「放太久的草稿」用）
    var draftDrawer: String?
    var templates: [String]
    var projectNames: [String]
    var todos: [Todo]
    var doneTodos: [Todo]
    var notes: [NoteInfo]
    var archivedNotes: [ArchivedNote]
    var projects: [ProjectInfo]
    var expenses: [ExpenseInfo]
    var monthSpent: Int
    var monthBudget: Int?
    var gear: [GearInfoRow]
    var awaitingConfirm: [ConfirmRow] = []

    static let maxTodos = 300
    static let maxNotes = 120
    static let excerptLength = 1000

    @MainActor
    static func build(_ context: ModelContext, now: Date = Date()) -> MuseSnapshot {
        let lists = (try? context.fetch(FetchDescriptor<TodoList>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        let drawers = (try? context.fetch(FetchDescriptor<Drawer>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        let userTemplates = (try? context.fetch(FetchDescriptor<UserTemplate>())) ?? []
        let projects = (try? context.fetch(FetchDescriptor<Project>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []

        var todoFetch = FetchDescriptor<TodoItem>(predicate: #Predicate { !$0.isDone })
        todoFetch.fetchLimit = maxTodos
        let todos = ((try? context.fetch(todoFetch)) ?? []).sorted {
            ($0.dueDate ?? .distantFuture, $0.createdAt) < ($1.dueDate ?? .distantFuture, $1.createdAt)
        }

        let weekAgo = now.addingTimeInterval(-31 * 86400)   // 摘要的「這個月完成幾件」要用
        var doneFetch = FetchDescriptor<TodoItem>(predicate: #Predicate { $0.isDone },
                                                  sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        doneFetch.fetchLimit = 200
        let doneTodos = ((try? context.fetch(doneFetch)) ?? []).filter { ($0.doneAt ?? .distantPast) >= weekAgo }.prefix(200)

        let month = SpendStats.monthRange(now)
        let monthStart = month.start, monthEnd = month.end
        let expenses = (try? context.fetch(FetchDescriptor<Expense>(
            predicate: #Predicate { $0.date >= monthStart && $0.date < monthEnd },
            sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? []
        let gear = (try? context.fetch(FetchDescriptor<GearItem>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        let projectName: (UUID?) -> String? = { id in id.flatMap { pid in projects.first { $0.id == pid }?.name } }
        let kits = (try? context.fetch(FetchDescriptor<GearKit>())) ?? []
        let allExpenses = (try? context.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.projectID != nil && !$0.isDeposit }))) ?? []
        var spentByProject: [UUID: Int] = [:]
        for e in allExpenses { if let p = e.projectID { spentByProject[p, default: 0] += e.amount } }
        let monthSpent = expenses.filter { !$0.isDeposit }.reduce(0) { $0 + $1.amount }
        let budget = MoneySettings.monthlyBudget

        // 未來 30 天（含今天、也含逾期未完成的待辦）
        let cal = Calendar.current
        let today0 = cal.startOfDay(for: now)
        let horizon = cal.date(byAdding: .day, value: 31, to: today0) ?? now
        var upcoming: [(Date, UpcomingRow)] = []
        for t in todos {
            guard let d = t.dueDate, d < horizon else { continue }
            upcoming.append((d, UpcomingRow(type: "todo", id: t.id.uuidString, title: t.title,
                                            date: MuseDate.format(d, hasTime: t.hasTime), project: projectName(t.projectID), list: t.list?.name)))
        }
        for p in projects where !p.finished {
            for m in p.liveMilestones where !m.done && m.date >= today0 && m.date < horizon {
                upcoming.append((m.date, UpcomingRow(type: "milestone", id: m.id.uuidString, title: m.title,
                                                     date: MuseDate.format(m.date, hasTime: m.hasTime), project: p.name)))
            }
            if let d = p.deadline, d >= today0, d < horizon {
                upcoming.append((d, UpcomingRow(type: "deadline", id: p.id.uuidString, title: "\(p.name) \(p.deadlineLabel)",
                                                date: MuseDate.format(d, hasTime: false), project: p.name)))
            }
            if let d = p.startDate, d >= today0, d < horizon {
                upcoming.append((d, UpcomingRow(type: "start", id: p.id.uuidString, title: "\(p.name) \(p.startLabel)",
                                                date: MuseDate.format(d, hasTime: false), project: p.name)))
            }
        }
        upcoming.sort { $0.0 < $1.0 }

        var noteFetch = FetchDescriptor<Note>(predicate: #Predicate { !$0.archived },
                                              sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        noteFetch.fetchLimit = maxNotes
        let notes = (try? context.fetch(noteFetch)) ?? []
        var archivedFetch = FetchDescriptor<Note>(predicate: #Predicate { $0.archived },
                                                  sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        archivedFetch.fetchLimit = 100
        let archived = (try? context.fetch(archivedFetch)) ?? []

        let noteRows: [NoteInfo] = notes.map { n in
                NoteInfo(id: n.id.uuidString,
                         title: n.headline,
                         drawer: n.drawer?.name,
                         project: n.project?.name,
                         updated: MuseDate.format(n.updatedAt, hasTime: true),
                         excerpt: String(n.bodyText.prefix(excerptLength)),
                         pinned: n.pinned ? true : nil,
                         due: n.dueDate.map { MuseDate.format($0, hasTime: false) },
                         truncated: n.museTruncated,
                         rich: n.museRich,
                         blocks: n.museRich ? n.museBlockSummary : nil)
        }
        let projectRows: [ProjectInfo] = projects.map { p in
                ProjectInfo(id: p.id.uuidString,
                            name: p.name,
                            kind: p.kindRaw,
                            start: p.startDate.map { MuseDate.format($0, hasTime: false) },
                            deadline: p.deadline.map { MuseDate.format($0, hasTime: false) },
                            finished: p.finished,
                            milestones: p.sortedMilestones.map {
                                MilestoneInfo(id: $0.id.uuidString,
                                              title: $0.title, date: MuseDate.format($0.date, hasTime: $0.hasTime),
                                              done: $0.done, tentative: $0.tentative ? true : nil)
                            },
                            budget: p.budget,
                            spent: spentByProject[p.id],
                            course: projectName(p.courseID),
                            classSlots: p.kind == .course && !p.classSlots.isEmpty ? p.classSlots : nil,
                            geminiURL: p.kind == .course ? p.geminiURL : nil,
                            termStart: p.kind == .course ? p.termStart.map { MuseDate.format($0, hasTime: false) } : nil)
        }
        let expenseRows: [ExpenseInfo] = expenses.prefix(200).map { e in
                ExpenseInfo(id: e.id.uuidString, title: e.title, amount: e.amount, category: e.categoryKey,
                            date: MuseDate.format(e.date, hasTime: false), project: projectName(e.projectID))
            }
        let todoRows: [Todo] = todos.map { todoRow($0, projectName: projectName) }
        let doneRows: [Todo] = doneTodos.map { todoRow($0, projectName: projectName) }
        let gearRows: [GearInfoRow] = gear.map { GearInfoRow(id: $0.id.uuidString, name: $0.name, group: $0.group, ownership: $0.defaultOwnership) }

        let iso = ISO8601DateFormatter()
        return MuseSnapshot(
            generatedAt: iso.string(from: now),
            today: MuseDate.format(now, hasTime: false),
            courses: projects.filter { $0.kind == .course }.map(\.name),
            gearKits: kits.map(\.name),
            monthRemaining: budget > 0 ? budget - monthSpent : nil,
            upcoming: upcoming.map { $0.1 },
            lists: lists.map(\.name),
            drawers: drawers.map(\.name),
            draftDrawer: drawers.with(.draft)?.name,
            templates: NoteTemplate.all.map(\.name) + userTemplates.map(\.name),
            projectNames: projects.filter { !$0.finished }.map(\.name),
            todos: todoRows,
            doneTodos: doneRows,
            notes: noteRows,
            archivedNotes: archived.map {
                ArchivedNote(id: $0.id.uuidString, title: $0.headline, drawer: $0.drawer?.name,
                             updated: MuseDate.format($0.updatedAt, hasTime: true))
            },
            projects: projectRows,
            expenses: expenseRows,
            monthSpent: monthSpent,
            monthBudget: budget > 0 ? budget : nil,
            gear: gearRows,
            awaitingConfirm: MuseConfirm.load().map {
                ConfirmRow(label: $0.item.label ?? $0.item.action ?? "", name: $0.name, reason: $0.reasonText, from: $0.sourceName)
            }
        )
    }

    private static func todoRow(_ t: TodoItem, projectName: (UUID?) -> String?) -> Todo {
        let subs = t.subtasks.map { ($0.done ? "✓ " : "") + $0.title }
        return Todo(id: t.id.uuidString,
                    title: t.title,
                    due: t.dueDate.map { MuseDate.format($0, hasTime: t.hasTime) },
                    list: t.list?.name,
                    flagged: t.isFlagged ? true : nil,
                    notes: t.notes.isEmpty ? nil : String(t.notes.prefix(300)),
                    repeatRule: t.repeatRule == "none" ? nil : t.repeatRule,
                    subtasks: subs.isEmpty ? nil : subs,
                    project: projectName(t.projectID),
                    doneAt: t.doneAt.map { MuseDate.format($0, hasTime: true) })
    }
}

extension Note {
    /// 快照用的內容摘要：「照片 3 張、分鏡 12 格、機位圖 1 張、PDF 8 頁」。
    var museBlockSummary: String? {
        var photos = photoFileNames.count, frames = 0, plans = 0, tables = 0, audio = 0, refs = 0
        func walk(_ bs: [Block]) {
            for b in bs {
                if b.photo != nil { photos += 1 }
                if b.type == .storyboard { frames += (b.frames ?? []).count }
                if b.type == .cameraPlan { plans += 1 }
                if b.type == .table { tables += 1 }
                if b.type == .audio { audio += 1 }
                if b.type == .noteRef { refs += 1 }
                walk(b.children)
            }
        }
        if hasBlocks { walk(blocks) }
        var parts: [String] = []
        if kindRaw == "pdf" { parts.append("PDF \(pdfPages) 頁") }
        if photos > 0 { parts.append("照片 \(photos) 張") }
        if frames > 0 { parts.append("分鏡 \(frames) 格") }
        if plans > 0 { parts.append("機位圖 \(plans) 張") }
        if tables > 0 { parts.append("表格 \(tables) 個") }
        if audio > 0 { parts.append("錄音 \(audio) 段") }
        if refs > 0 { parts.append("引用筆記 \(refs) 則") }
        if isScript { parts.append("劇本") }
        return parts.isEmpty ? nil : parts.joined(separator: "、")
    }
}
