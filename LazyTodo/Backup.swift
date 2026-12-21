import Foundation
import SwiftData

// MARK: - 可存成 JSON 的資料（備份與「最近刪除」共用）

struct NoteDTO: Codable {
    var id: UUID
    var text: String
    var kindRaw: String
    var urlString: String?
    var linkTitle: String?
    var sourceName: String?
    var photoFileNames: [String]
    var createdAt: Date
    var updatedAt: Date
    var dueDate: Date?
    var convertedToTodo: Bool
    var visited: Bool
    var drawerID: UUID?
    var projectID: UUID?
    var blocksData: Data?
    var iconName: String?
    var coverColorKey: String?
    var isScript: Bool
    var pinned: Bool
    var archived: Bool
    var coverStyle: String?
    var coverPhoto: String?
    var pdfFileName: String?
    var pdfPages: Int
    var sectionOverride: Int?
    var pdfOCRPending: Bool? = nil      // 舊備份沒有

    init(_ n: Note) {
        id = n.id; text = n.text; kindRaw = n.kindRaw; urlString = n.urlString; linkTitle = n.linkTitle
        sourceName = n.sourceName; photoFileNames = n.photoFileNames; createdAt = n.createdAt; updatedAt = n.updatedAt
        dueDate = n.dueDate; convertedToTodo = n.convertedToTodo; visited = n.visited; drawerID = n.drawer?.id
        projectID = n.project?.id; blocksData = n.blocksData; iconName = n.iconName; coverColorKey = n.coverColorKey
        isScript = n.isScript; pinned = n.pinned; archived = n.archived; coverStyle = n.coverStyle; coverPhoto = n.coverPhoto
        pdfFileName = n.pdfFileName; pdfPages = n.pdfPages; sectionOverride = n.sectionOverride
        pdfOCRPending = n.pdfOCRPending ? true : nil
    }

    @MainActor
    func make(in ctx: ModelContext, drawers: [Drawer], projects: [Project]) -> Note {
        let n = Note(text: text)
        n.id = id; n.kindRaw = kindRaw; n.urlString = urlString; n.linkTitle = linkTitle; n.sourceName = sourceName
        n.photoFileNames = photoFileNames; n.createdAt = createdAt; n.updatedAt = updatedAt; n.dueDate = dueDate
        n.convertedToTodo = convertedToTodo; n.visited = visited; n.blocksData = blocksData; n.iconName = iconName
        n.coverColorKey = coverColorKey; n.isScript = isScript; n.pinned = pinned; n.archived = archived
        n.coverStyle = coverStyle; n.coverPhoto = coverPhoto; n.pdfFileName = pdfFileName; n.pdfPages = pdfPages
        n.sectionOverride = sectionOverride
        n.pdfOCRPending = pdfOCRPending ?? false
        ctx.insert(n)
        n.drawer = drawers.first { $0.id == drawerID }
        n.project = projects.first { $0.id == projectID }
        return n
    }

    /// 用到的檔案（照片、PDF）。
    var files: [String] {
        var all = photoFileNames + (coverPhoto.map { [$0] } ?? [])
        if let d = blocksData, let bs = try? JSONDecoder().decode([Block].self, from: d) {
            func names(_ bs: [Block]) -> [String] { bs.flatMap { (b: Block) -> [String] in (b.photo.map { [$0] } ?? []) + names(b.children) } }
            all += names(bs)
        }
        return all
    }
}

struct DrawerDTO: Codable {
    var id: UUID; var name: String; var icon: String; var colorKey: String; var keywords: [String]; var sortIndex: Int; var createdAt: Date
    var role: String? = nil             // 舊備份沒有
}

struct TodoListDTO: Codable {
    var id: UUID; var name: String; var colorKey: String; var icon: String; var sortIndex: Int; var createdAt: Date
}

struct TodoDTO: Codable {
    var id: UUID; var title: String; var dueDate: Date?; var hasTime: Bool; var isDone: Bool; var doneAt: Date?
    var createdAt: Date; var sourceNoteID: UUID?; var notes: String; var isFlagged: Bool; var listID: UUID?
    var repeatRule: String; var remindOffsets: [Int]; var subtasksData: Data?; var projectID: UUID?
    var sortIndex: Int; var showInCalendar: Bool
    var repeatSpawned: Bool? = nil; var spawnedNextID: UUID? = nil   // 舊備份沒有
}

struct MilestoneDTO: Codable {
    var id: UUID; var title: String; var date: Date; var hasTime: Bool; var tentative: Bool; var done: Bool
    var doneAt: Date?; var icon: String; var templateID: String?; var noteID: UUID?; var remindEve: Bool
    var remindDay: Bool; var projectID: UUID?; var createdAt: Date
    var eventID: String? = nil          // 舊備份沒有
}

struct ProjectDTO: Codable {
    var id: UUID; var name: String; var icon: String; var colorKey: String; var kindRaw: String
    var startDate: Date?; var startLabel: String; var deadline: Date?; var deadlineLabel: String
    var remindDays: [Int]; var courseID: UUID?; var finished: Bool; var syncCalendar: Bool
    var sourceMilestoneID: UUID?; var sourceBlockID: UUID?; var createdAt: Date
    var milestones: [MilestoneDTO]
    var budget: Int? = nil; var members: [String]? = nil
    var overdueMuted: Bool? = nil
    var classSlots: String? = nil; var geminiURL: String? = nil; var termStart: Date? = nil   // 舊備份沒有
}

struct ExpenseDTO: Codable {
    var id: UUID; var amount: Int; var title: String; var categoryKey: String; var date: Date; var projectID: UUID?
    var paidBy: String; var splitWith: [String]; var sourceKind: String; var sourceNoteID: UUID?; var sourceBlockID: UUID?
    var isDeposit: Bool; var depositReturned: Bool; var receiptPhoto: String?; var memo: String; var createdAt: Date
}

struct GearItemDTO: Codable {
    var id: UUID; var name: String; var icon: String; var group: String; var owned: Bool; var defaultOwnership: String
    var defaultLender: String; var rentPerDay: Int; var deposit: Int; var sortIndex: Int; var createdAt: Date
}

struct GearKitDTO: Codable {
    var id: UUID; var name: String; var icon: String; var itemIDsRaw: [String]; var createdAt: Date
}

struct PromptDTO: Codable {
    var id: UUID; var name: String; var body: String; var scope: String; var sortIndex: Int; var builtinKey: String?; var createdAt: Date
}

struct TemplateDTO: Codable {
    var id: UUID; var name: String; var icon: String; var summary: String; var blocksData: Data?
    var isScript: Bool; var drawerName: String?; var createdAt: Date
}

struct BackupFile: Codable {
    var version = 1
    var createdAt = Date()
    var drawers: [DrawerDTO] = []
    var lists: [TodoListDTO] = []
    var notes: [NoteDTO] = []
    var todos: [TodoDTO] = []
    var projects: [ProjectDTO] = []
    var templates: [TemplateDTO] = []
    // 舊備份沒有這些（選填才讀得到舊檔）
    var expenses: [ExpenseDTO]? = nil
    var gearItems: [GearItemDTO]? = nil
    var gearKits: [GearKitDTO]? = nil
    var prompts: [PromptDTO]? = nil
    /// 檔案內容：資料夾／檔名 → 內容（照片、PDF、自訂圖示）
    var files: [String: Data] = [:]
}

// MARK: - 備份與還原

enum Backup {
    /// App Group 裡要一起備份的檔案資料夾（照片、PDF、自訂圖示、課堂錄音）。
    static let folders = ["Photos", "PDFs", "Icons", "Audio"]

    /// 資料夾裡所有檔案的相對路徑（含子資料夾，例如錄音的 <id>/seg-000.m4a）。
    static func filePaths(in dir: URL) -> [String] {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        let base = dir.standardizedFileURL.path
        var out: [String] = []
        for case let u as URL in e where (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            let p = u.standardizedFileURL.path
            guard p.hasPrefix(base + "/") else { continue }
            out.append(String(p.dropFirst(base.count + 1)))
        }
        return out.sorted()
    }

    /// 匯出全部資料成一個檔案（含照片、PDF、自訂圖示、錄音），可存到「檔案」或傳到電腦。
    @MainActor
    static func export(_ ctx: ModelContext) -> URL? {
        let b = snapshot(ctx)
        return write(b)
    }

    /// 資料庫裡的東西（不含檔案內容）。
    @MainActor
    static func snapshot(_ ctx: ModelContext) -> BackupFile {
        var b = BackupFile()
        b.drawers = ((try? ctx.fetch(FetchDescriptor<Drawer>())) ?? []).map {
            DrawerDTO(id: $0.id, name: $0.name, icon: $0.icon, colorKey: $0.colorKey, keywords: $0.keywords, sortIndex: $0.sortIndex, createdAt: $0.createdAt,
                      role: $0.role.isEmpty ? nil : $0.role)
        }
        b.lists = ((try? ctx.fetch(FetchDescriptor<TodoList>())) ?? []).map {
            TodoListDTO(id: $0.id, name: $0.name, colorKey: $0.colorKey, icon: $0.icon, sortIndex: $0.sortIndex, createdAt: $0.createdAt)
        }
        b.notes = ((try? ctx.fetch(FetchDescriptor<Note>())) ?? []).map(NoteDTO.init)
        b.todos = ((try? ctx.fetch(FetchDescriptor<TodoItem>())) ?? []).map {
            TodoDTO(id: $0.id, title: $0.title, dueDate: $0.dueDate, hasTime: $0.hasTime, isDone: $0.isDone, doneAt: $0.doneAt,
                    createdAt: $0.createdAt, sourceNoteID: $0.sourceNoteID, notes: $0.notes, isFlagged: $0.isFlagged,
                    listID: $0.list?.id, repeatRule: $0.repeatRule, remindOffsets: $0.remindOffsets, subtasksData: $0.subtasksData,
                    projectID: $0.projectID, sortIndex: $0.sortIndex, showInCalendar: $0.showInCalendar,
                    repeatSpawned: $0.repeatSpawned ? true : nil, spawnedNextID: $0.spawnedNextID)
        }
        b.projects = ((try? ctx.fetch(FetchDescriptor<Project>())) ?? []).map { p in
            ProjectDTO(id: p.id, name: p.name, icon: p.icon, colorKey: p.colorKey, kindRaw: p.kindRaw, startDate: p.startDate,
                       startLabel: p.startLabel, deadline: p.deadline, deadlineLabel: p.deadlineLabel, remindDays: p.remindDays,
                       courseID: p.courseID, finished: p.finished, syncCalendar: p.syncCalendar,
                       sourceMilestoneID: p.sourceMilestoneID, sourceBlockID: p.sourceBlockID, createdAt: p.createdAt,
                       // 剛刪掉的里程碑不能讀（會閃退）；依 id 排序，內容沒變時每次匯出都一樣
                       milestones: p.liveMilestones.sorted { $0.id.uuidString < $1.id.uuidString }.map { m in
                           MilestoneDTO(id: m.id, title: m.title, date: m.date, hasTime: m.hasTime, tentative: m.tentative,
                                        done: m.done, doneAt: m.doneAt, icon: m.icon, templateID: m.templateID, noteID: m.noteID,
                                        remindEve: m.remindEve, remindDay: m.remindDay, projectID: m.projectID, createdAt: m.createdAt,
                                        eventID: m.eventID)
                       },
                       budget: p.budget, members: p.members, overdueMuted: p.overdueMuted ? true : nil,
                       classSlots: p.classSlots.isEmpty ? nil : p.classSlots, geminiURL: p.geminiURL, termStart: p.termStart)
        }
        b.expenses = ((try? ctx.fetch(FetchDescriptor<Expense>())) ?? []).map {
            ExpenseDTO(id: $0.id, amount: $0.amount, title: $0.title, categoryKey: $0.categoryKey, date: $0.date, projectID: $0.projectID,
                       paidBy: $0.paidBy, splitWith: $0.splitWith, sourceKind: $0.sourceKind, sourceNoteID: $0.sourceNoteID,
                       sourceBlockID: $0.sourceBlockID, isDeposit: $0.isDeposit, depositReturned: $0.depositReturned,
                       receiptPhoto: $0.receiptPhoto, memo: $0.memo, createdAt: $0.createdAt)
        }
        b.gearItems = ((try? ctx.fetch(FetchDescriptor<GearItem>())) ?? []).map {
            GearItemDTO(id: $0.id, name: $0.name, icon: $0.icon, group: $0.group, owned: $0.owned, defaultOwnership: $0.defaultOwnership,
                        defaultLender: $0.defaultLender, rentPerDay: $0.rentPerDay, deposit: $0.deposit, sortIndex: $0.sortIndex, createdAt: $0.createdAt)
        }
        b.gearKits = ((try? ctx.fetch(FetchDescriptor<GearKit>())) ?? []).map {
            GearKitDTO(id: $0.id, name: $0.name, icon: $0.icon, itemIDsRaw: $0.itemIDsRaw, createdAt: $0.createdAt)
        }
        b.prompts = ((try? ctx.fetch(FetchDescriptor<PromptTemplate>())) ?? []).map {
            PromptDTO(id: $0.id, name: $0.name, body: $0.body, scope: $0.scope, sortIndex: $0.sortIndex, builtinKey: $0.builtinKey, createdAt: $0.createdAt)
        }
        b.templates = ((try? ctx.fetch(FetchDescriptor<UserTemplate>())) ?? []).map {
            TemplateDTO(id: $0.id, name: $0.name, icon: $0.icon, summary: $0.summary, blocksData: $0.blocksData,
                        isScript: $0.isScript, drawerName: $0.drawerName, createdAt: $0.createdAt)
        }
        return b
    }

    @MainActor
    private static func write(_ b: BackupFile) -> URL? {
        // 照片、PDF 不能整包讀進記憶體再轉 JSON（檔案一多 App 會被系統砍掉＝閃退）。
        // 先寫資料部分，再一個檔案一個檔案以 base64 串流寫進 "files"，格式跟以前一樣，舊版也還原得了。
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmm"
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let outDir = docs.appendingPathComponent("金魚腦備份", isDirectory: true)
        try? fm.createDirectory(at: outDir, withIntermediateDirectories: true)
        let url = outDir.appendingPathComponent("金魚腦備份-\(df.string(from: Date())).json")
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let headData = try? enc.encode(b),
              var head = try? JSONSerialization.jsonObject(with: headData) as? [String: Any] else { return nil }
        head.removeValue(forKey: "files")
        guard let headOut = try? JSONSerialization.data(withJSONObject: head),
              let last = headOut.lastIndex(of: UInt8(ascii: "}")) else { return nil }
        try? fm.removeItem(at: url)
        guard fm.createFile(atPath: url.path, contents: nil), let h = try? FileHandle(forWritingTo: url) else { return nil }
        defer { try? h.close() }
        do {
            try h.write(contentsOf: headOut[headOut.startIndex..<last])
            try h.write(contentsOf: Data(",\"files\":{".utf8))
            var first = true
            if let base = SharedStore.containerURL {
                for f in folders {
                    let dir = base.appendingPathComponent(f, isDirectory: true)
                    for name in filePaths(in: dir) {
                        try autoreleasepool {
                            guard let d = try? Data(contentsOf: dir.appendingPathComponent(name), options: .alwaysMapped),
                                  let key = try? JSONEncoder().encode("\(f)/\(name)") else { return }
                            if !first { try h.write(contentsOf: Data(",".utf8)) }
                            first = false
                            try h.write(contentsOf: key)
                            try h.write(contentsOf: Data(":\"".utf8))
                            try h.write(contentsOf: d.base64EncodedData())
                            try h.write(contentsOf: Data("\"".utf8))
                        }
                    }
                }
            }
            try h.write(contentsOf: Data("}}".utf8))
        } catch {
            try? fm.removeItem(at: url)
            return nil
        }
        return url
    }

    /// 從備份還原：已經有的（同一個 id）不動，只把缺的加回來，不會覆蓋或刪掉現有資料。
    @MainActor
    static func restore(from url: URL, into ctx: ModelContext) -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), let b = try? dec.decode(BackupFile.self, from: data) else {
            return "讀不到這個備份檔"
        }
        return apply(b, filesFrom: nil, into: ctx)
    }

    /// 從自動備份資料夾還原（資料.json＋照片／PDF／圖示／錄音資料夾）。
    @MainActor
    static func restore(folder: URL, into ctx: ModelContext) -> String {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(AutoBackup.dataFile)),
              let b = try? dec.decode(BackupFile.self, from: data) else {
            return "讀不到這份備份"
        }
        return apply(b, filesFrom: folder, into: ctx)
    }

    /// 還原的共同部分：已經有的（同一個 id）不動，只把缺的加回來。
    /// `filesFrom`：自動備份資料夾（檔案放在裡面的 Photos／PDFs／Icons／Audio），缺的才複製回去。
    @MainActor
    static func apply(_ b: BackupFile, filesFrom dir: URL?, into ctx: ModelContext) -> String {
        var added = 0

        var drawers = (try? ctx.fetch(FetchDescriptor<Drawer>())) ?? []
        for d in b.drawers where !drawers.contains(where: { $0.id == d.id || $0.name == d.name }) {
            let x = Drawer(name: d.name, icon: d.icon, colorKey: d.colorKey, keywords: d.keywords, sortIndex: d.sortIndex)
            x.id = d.id; x.createdAt = d.createdAt; x.role = d.role ?? ""
            ctx.insert(x); drawers.append(x)
        }
        // 名稱相同的抽屜當成同一個
        func drawer(_ id: UUID?) -> UUID? {
            guard let id else { return nil }
            if drawers.contains(where: { $0.id == id }) { return id }
            let name = b.drawers.first { $0.id == id }?.name
            return drawers.first { $0.name == name }?.id
        }

        var lists = (try? ctx.fetch(FetchDescriptor<TodoList>())) ?? []
        for l in b.lists where !lists.contains(where: { $0.id == l.id || $0.name == l.name }) {
            let x = TodoList(name: l.name, colorKey: l.colorKey, icon: l.icon, sortIndex: l.sortIndex)
            x.id = l.id; x.createdAt = l.createdAt
            ctx.insert(x); lists.append(x)
        }

        var projects = (try? ctx.fetch(FetchDescriptor<Project>())) ?? []
        for p in b.projects where !projects.contains(where: { $0.id == p.id }) {
            let x = Project(name: p.name, kind: p.kindRaw, icon: p.icon)
            x.id = p.id; x.colorKey = p.colorKey; x.startDate = p.startDate; x.startLabel = p.startLabel
            x.deadline = p.deadline; x.deadlineLabel = p.deadlineLabel; x.remindDays = p.remindDays
            x.courseID = p.courseID; x.finished = p.finished; x.syncCalendar = p.syncCalendar
            x.sourceMilestoneID = p.sourceMilestoneID; x.sourceBlockID = p.sourceBlockID; x.createdAt = p.createdAt
            x.budget = p.budget; x.members = p.members ?? []
            x.overdueMuted = p.overdueMuted ?? false
            x.classSlots = p.classSlots ?? ""; x.geminiURL = p.geminiURL; x.termStart = p.termStart
            ctx.insert(x)
            for m in p.milestones {
                let y = Milestone(title: m.title, date: m.date)
                y.id = m.id; y.hasTime = m.hasTime; y.tentative = m.tentative; y.done = m.done; y.doneAt = m.doneAt
                y.icon = m.icon; y.templateID = m.templateID; y.noteID = m.noteID; y.remindEve = m.remindEve
                y.remindDay = m.remindDay; y.projectID = m.projectID; y.createdAt = m.createdAt
                y.eventID = m.eventID
                ctx.insert(y)
                y.project = x
            }
            projects.append(x)
            added += 1
        }

        let noteIDs = Set(((try? ctx.fetch(FetchDescriptor<Note>())) ?? []).map(\.id))
        for n in b.notes where !noteIDs.contains(n.id) {
            var copy = n
            copy.drawerID = drawer(n.drawerID)
            _ = copy.make(in: ctx, drawers: drawers, projects: projects)
            added += 1
        }

        let todoIDs = Set(((try? ctx.fetch(FetchDescriptor<TodoItem>())) ?? []).map(\.id))
        for t in b.todos where !todoIDs.contains(t.id) {
            let x = TodoItem(title: t.title, dueDate: t.dueDate, hasTime: t.hasTime)
            x.id = t.id; x.isDone = t.isDone; x.doneAt = t.doneAt; x.createdAt = t.createdAt; x.sourceNoteID = t.sourceNoteID
            x.notes = t.notes; x.isFlagged = t.isFlagged; x.repeatRule = t.repeatRule; x.remindOffsets = t.remindOffsets
            x.subtasksData = t.subtasksData; x.projectID = t.projectID; x.sortIndex = t.sortIndex; x.showInCalendar = t.showInCalendar
            x.repeatSpawned = t.repeatSpawned ?? false; x.spawnedNextID = t.spawnedNextID
            ctx.insert(x)
            let listName = b.lists.first { $0.id == t.listID }?.name
            x.list = lists.first { $0.id == t.listID } ?? lists.first { $0.name == listName }
            added += 1
        }

        let tplIDs = Set(((try? ctx.fetch(FetchDescriptor<UserTemplate>())) ?? []).map(\.id))
        for t in b.templates where !tplIDs.contains(t.id) {
            let x = UserTemplate(name: t.name, icon: t.icon, summary: t.summary, blocks: [], isScript: t.isScript, drawerName: t.drawerName)
            x.id = t.id; x.blocksData = t.blocksData; x.createdAt = t.createdAt
            ctx.insert(x)
        }

        let expenseIDs = Set(((try? ctx.fetch(FetchDescriptor<Expense>())) ?? []).map(\.id))
        for e in b.expenses ?? [] where !expenseIDs.contains(e.id) {
            let x = Expense(amount: e.amount, title: e.title, categoryKey: e.categoryKey, date: e.date)
            x.id = e.id; x.projectID = e.projectID; x.paidBy = e.paidBy; x.splitWith = e.splitWith; x.sourceKind = e.sourceKind
            x.sourceNoteID = e.sourceNoteID; x.sourceBlockID = e.sourceBlockID; x.isDeposit = e.isDeposit
            x.depositReturned = e.depositReturned; x.receiptPhoto = e.receiptPhoto; x.memo = e.memo; x.createdAt = e.createdAt
            ctx.insert(x)
            added += 1
        }
        let gearIDs = Set(((try? ctx.fetch(FetchDescriptor<GearItem>())) ?? []).map(\.id))
        for g in b.gearItems ?? [] where !gearIDs.contains(g.id) {
            let x = GearItem(name: g.name, group: g.group, icon: g.icon)
            x.id = g.id; x.owned = g.owned; x.defaultOwnership = g.defaultOwnership; x.defaultLender = g.defaultLender
            x.rentPerDay = g.rentPerDay; x.deposit = g.deposit; x.sortIndex = g.sortIndex; x.createdAt = g.createdAt
            ctx.insert(x)
        }
        let kitIDs = Set(((try? ctx.fetch(FetchDescriptor<GearKit>())) ?? []).map(\.id))
        for k in b.gearKits ?? [] where !kitIDs.contains(k.id) {
            let x = GearKit(name: k.name)
            x.id = k.id; x.icon = k.icon; x.itemIDsRaw = k.itemIDsRaw; x.createdAt = k.createdAt
            ctx.insert(x)
        }

        let promptIDs = Set(((try? ctx.fetch(FetchDescriptor<PromptTemplate>())) ?? []).map(\.id))
        for p in b.prompts ?? [] where !promptIDs.contains(p.id) {
            let x = PromptTemplate(name: p.name, body: p.body, scope: p.scope, sortIndex: p.sortIndex, builtinKey: p.builtinKey)
            x.id = p.id; x.createdAt = p.createdAt
            ctx.insert(x)
        }

        if let base = SharedStore.containerURL {
            for (path, d) in b.files {
                let u = base.appendingPathComponent(path)
                guard !FileManager.default.fileExists(atPath: u.path) else { continue }
                try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? d.write(to: u)
            }
            if let dir {
                let fm = FileManager.default
                for f in folders {
                    let src = dir.appendingPathComponent(f, isDirectory: true)
                    for rel in filePaths(in: src) {
                        let to = base.appendingPathComponent(f).appendingPathComponent(rel)
                        guard !fm.fileExists(atPath: to.path) else { continue }
                        try? fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try? fm.copyItem(at: src.appendingPathComponent(rel), to: to)
                    }
                }
            }
        }
        try? ctx.save()
        return added == 0 ? "備份裡的東西都已經在了，沒有新增" : "已還原 \(added) 筆（現有的資料沒有動）"
    }
}

// MARK: - 最近刪除（30 天內可以救回）

enum NoteTrash {
    struct Entry: Codable, Identifiable {
        var note: NoteDTO
        var deletedAt: Date
        var id: UUID { note.id }
    }

    private static var dir: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let d = base.appendingPathComponent("Trash", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// 刪除筆記：先存進「最近刪除」，檔案（照片、PDF）先留著，30 天後才真的清掉。
    @MainActor
    static func trash(_ notes: [Note], in ctx: ModelContext) {
        for n in notes where !n.isGone {
            if let d = dir, let data = try? JSONEncoder().encode(Entry(note: NoteDTO(n), deletedAt: Date())) {
                try? data.write(to: d.appendingPathComponent(n.id.uuidString + ".json"), options: .atomic)
            }
            DraftBackup.clear(n.id)
            ctx.delete(n)
        }
        try? ctx.save()
        WidgetSync.refresh(ctx)
    }

    static func entries() -> [Entry] {
        guard let d = dir else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { u in
            guard let data = try? Data(contentsOf: u) else { return nil }
            return try? JSONDecoder().decode(Entry.self, from: data)
        }
        .sorted { $0.deletedAt > $1.deletedAt }
    }

    @MainActor
    static func restore(_ e: Entry, in ctx: ModelContext) {
        let drawers = (try? ctx.fetch(FetchDescriptor<Drawer>())) ?? []
        let projects = (try? ctx.fetch(FetchDescriptor<Project>())) ?? []
        _ = e.note.make(in: ctx, drawers: drawers, projects: projects)
        try? ctx.save()
        remove(e.id)
        WidgetSync.refresh(ctx)
    }

    /// 永久刪除：連照片、PDF 一起清（別的筆記還在用的不刪）。
    @MainActor
    static func purge(_ e: Entry, in ctx: ModelContext) {
        let others = (try? ctx.fetch(FetchDescriptor<Note>())) ?? []
        var used = Set<String>()
        for n in others { used.formUnion(n.allPhotoNames) }
        let trashedOthers = entries().filter { $0.id != e.id }
        for t in trashedOthers { used.formUnion(t.note.files) }
        for f in e.note.files where !used.contains(f) { PhotoStore.delete(f) }
        if let p = e.note.pdfFileName, !others.contains(where: { $0.pdfFileName == p }) { PDFStore.delete(p) }
        // 課堂錄音
        if let d = e.note.blocksData, let bs = try? JSONDecoder().decode([Block].self, from: d) {
            let usedAudio = Set(others.flatMap { AudioStore.files(in: $0.blocksOrLegacy) })
            for f in AudioStore.files(in: bs) where !usedAudio.contains(f) { AudioStore.delete(f) }
        }
        remove(e.id)
    }

    /// 開 App 時清掉超過 30 天的。
    @MainActor
    static func purgeExpired(in ctx: ModelContext) {
        let limit = Date().addingTimeInterval(-30 * 86400)
        for e in entries() where e.deletedAt < limit { purge(e, in: ctx) }
    }

    private static func remove(_ id: UUID) {
        guard let d = dir else { return }
        try? FileManager.default.removeItem(at: d.appendingPathComponent(id.uuidString + ".json"))
    }
}
