import Foundation
import SwiftData

/// 抽屜：筆記的分類。名稱、圖示、顏色、關鍵字都可以使用者自己改。
@Model
final class Drawer {
    var id: UUID = UUID()
    var name: String = ""
    var icon: String = "tray"          // SF Symbols 名稱
    var colorKey: String = "blue"      // 對應 DrawerColor
    var keywords: [String] = []        // 自動歸類關鍵字
    var sortIndex: Int = 0
    var createdAt: Date = Date()
    /// 特殊用途（film 拍片／draft 草稿／shopping 要買），提醒與自動歸類認這個，不認名稱，所以抽屜改名也照樣有效。
    var role: String = ""

    @Relationship(deleteRule: .nullify, inverse: \Note.drawer)
    var notes: [Note] = []

    init(name: String, icon: String = "tray", colorKey: String = "blue", keywords: [String] = [], sortIndex: Int = 0) {
        self.name = name
        self.icon = icon
        self.colorKey = colorKey
        self.keywords = keywords
        self.sortIndex = sortIndex
    }
}

/// 抽屜的特殊用途。舊資料還沒標用途時，退回用預設名稱找。
enum DrawerRole: String, CaseIterable {
    case film, draft, shopping

    var defaultName: String {
        switch self {
        case .film: return "拍片"
        case .draft: return "草稿"
        case .shopping: return "要買"
        }
    }
}

extension Drawer {
    /// 這個抽屜是不是某種用途（有標用途就看用途；沒標的舊資料看名稱）。
    func hasRole(_ r: DrawerRole) -> Bool {
        role.isEmpty ? name == r.defaultName : role == r.rawValue
    }
}

extension Array where Element == Drawer {
    /// 找某種用途的抽屜：先找有標這個用途的，沒有再找沒標用途、名稱是預設名稱的。
    func with(_ r: DrawerRole) -> Drawer? {
        first { $0.role == r.rawValue } ?? first { $0.role.isEmpty && $0.name == r.defaultName }
    }
}

/// 筆記：文字或網址（之後會加照片、畫板）。
@Model
final class Note {
    var id: UUID = UUID()
    var text: String = ""
    var kindRaw: String = "text"       // text / url / photo / pdf
    var urlString: String? = nil
    var linkTitle: String? = nil
    var sourceName: String? = nil      // Instagram / Threads / 網頁…
    var photoFileNames: [String] = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var dueDate: Date? = nil
    var convertedToTodo: Bool = false
    var visited: Bool = false          // 「去過了／已處理」
    var drawer: Drawer? = nil
    var blocksData: Data? = nil        // 區塊式內容（JSON）
    var iconName: String? = nil
    var coverColorKey: String? = nil
    var isScript: Bool = false         // 劇本模式
    var pinned: Bool = false           // 置頂
    var archived: Bool = false         // 收起來（草稿 3 天沒動、使用者選「收起來」）
    var coverStyle: String? = nil      // color / icon / photo
    var coverPhoto: String? = nil
    var project: Project? = nil        // 這則筆記是為了哪個專案
    var pdfFileName: String? = nil     // PDF 筆記的檔名（App Group 的 PDFs 資料夾）
    var pdfPages: Int = 0
    var sectionOverride: Int? = nil    // 使用者手動指定的專案分區
    var pdfOCRPending: Bool = false    // 掃描檔還沒做文字辨識

    init(text: String) {
        self.text = text
    }
}

/// 待辦。
@Model
final class TodoItem {
    var id: UUID = UUID()
    var title: String = ""
    var dueDate: Date? = nil
    var hasTime: Bool = false
    var isDone: Bool = false
    var doneAt: Date? = nil
    var createdAt: Date = Date()
    var sourceNoteID: UUID? = nil

    // 待辦頁新增欄位（全部有預設值，SwiftData 輕量遷移）
    var notes: String = ""
    var isFlagged: Bool = false
    var list: TodoList? = nil
    var repeatRule: String = "none"        // none／daily／weekly:1,3,5（1=週一…7=週日）／monthly／yearly
    var remindOffsets: [Int] = []          // 相對提醒時間（分鐘），例如 [-1440, 0]；空的＝預設（前 3 天／前 1 天／當天）
    var subtasksData: Data? = nil          // 子項目（JSON）
    var projectID: UUID? = nil
    var sortIndex: Int = 0
    var showInCalendar: Bool = true
    var repeatSpawned: Bool = false        // 重複待辦完成時已產生下一次
    var spawnedNextID: UUID? = nil         // 產生的下一次是哪一件（誤勾取消時用來收回）

    init(title: String, dueDate: Date? = nil, hasTime: Bool = false) {
        self.title = title
        self.dueDate = dueDate
        self.hasTime = hasTime
    }
}

extension Note {
    var url: URL? { urlString.flatMap(URL.init(string:)) }
    var sourceSlug: String? { AppSource.slug(for: url) }

    private var lines: [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// 卡片標題：網址筆記優先用網頁標題，否則取第一行。
    var headline: String {
        if let t = linkTitle, !t.isEmpty { return t }
        let first = lines.first ?? ""
        if first.isEmpty && !photoFileNames.isEmpty { return "照片" }
        if kindRaw == "url", first == urlString, let s = sourceName { return s }
        return first
    }

    /// 卡片內文：標題之外的其餘文字（網址本身不重複顯示）。
    var bodyText: String {
        if kindRaw == "pdf" { return "" }
        var rest = lines
        if linkTitle == nil || linkTitle?.isEmpty == true { rest = Array(rest.dropFirst()) }
        if let u = urlString { rest.removeAll { $0 == u } }
        return rest.joined(separator: "\n")
    }
}

/// 使用者自己存的範本（從一則筆記「存成範本」）。
@Model
final class UserTemplate {
    var id: UUID = UUID()
    var name: String = ""
    var icon: String = "emoji:memo"
    var summary: String = ""
    var blocksData: Data? = nil
    var isScript: Bool = false
    var drawerName: String? = nil
    var createdAt: Date = Date()

    init(name: String, icon: String = "emoji:memo", summary: String = "", blocks: [Block], isScript: Bool = false, drawerName: String? = nil) {
        self.name = name
        self.icon = icon
        self.summary = summary
        self.blocksData = try? JSONEncoder().encode(blocks)
        self.isScript = isScript
        self.drawerName = drawerName
    }

    var blocks: [Block] {
        guard let d = blocksData else { return [] }
        return (try? JSONDecoder().decode([Block].self, from: d)) ?? []
    }
}

/// 專案：為了哪件事（一部片、一門課、一趟旅行…）。和抽屜是兩種分類，一則筆記可以同時屬於兩者。
@Model
final class Project {
    var id: UUID = UUID()
    var name: String = ""
    var icon: String = "emoji:clapper"
    var colorKey: String = "purple"
    var kindRaw: String = "film"        // film / course / trip / app / blank
    var startDate: Date? = nil          // 重要日期（例如開拍日）
    var startLabel: String = "開拍"
    var deadline: Date? = nil           // 繳交期限
    var deadlineLabel: String = "交片"
    var remindDays: [Int] = [7, 1]      // 期限前幾天提醒
    var courseID: UUID? = nil           // 屬於哪個課程專案
    var finished: Bool = false
    var syncCalendar: Bool = false
    var sourceMilestoneID: UUID? = nil  // 由哪個里程碑轉來
    var sourceBlockID: UUID? = nil      // 由哪一行清單轉來
    var createdAt: Date = Date()
    var budget: Int? = nil              // 專案預算（新台幣元）
    var members: [String] = []          // 分帳的人（不含「我」；空＝只有我）
    // 課程（kind＝course）：上課時段「1 09:10-12:00;3 13:10-15:00」、Gemini 筆記本連結、學期第 1 週的日期
    var classSlots: String = ""
    var geminiURL: String? = nil
    var termStart: Date? = nil
    /// 逾期提醒關掉（false＝開，所以新專案和舊資料遷移後都是開）。
    var overdueMuted: Bool = false

    @Relationship(deleteRule: .nullify, inverse: \Note.project)
    var notes: [Note] = []

    @Relationship(deleteRule: .cascade, inverse: \Milestone.project)
    var milestones: [Milestone] = []

    init(name: String, kind: String = "film", icon: String = "emoji:clapper") {
        self.name = name
        self.kindRaw = kind
        self.icon = icon
    }
}

/// 里程碑：日期表裡的一行。可以打勾、各自提醒，旁邊有「開始寫」。
@Model
final class Milestone {
    var id: UUID = UUID()
    var title: String = ""
    var date: Date = Date()
    var hasTime: Bool = false
    var tentative: Bool = false         // 暫訂
    var done: Bool = false
    var doneAt: Date? = nil
    var icon: String = "emoji:calendar"
    var templateID: String? = nil       // 建議的範本
    var noteID: UUID? = nil             // 已經開始寫的筆記
    var remindEve: Bool = true          // 前一天 21:00
    var remindDay: Bool = true          // 當天 9:00
    var eventID: String? = nil          // 行事曆事件
    var projectID: UUID? = nil          // 這個里程碑已經轉成專案
    var createdAt: Date = Date()
    var project: Project? = nil

    init(title: String, date: Date) {
        self.title = title
        self.date = date
    }
}

extension Milestone {
    /// 過期幾天：今天到期＝0、逾期＝正數；還沒到或已完成＝nil。只算日期，不看時間。
    func overdueDays(now: Date = Date(), calendar cal: Calendar = .current) -> Int? {
        guard !done else { return nil }
        let d = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0
        return d >= 0 ? d : nil
    }
}

/// 今日頁「逾期未完成」區塊要顯示哪些：收起時整個區塊最多 3 張；今天到期一律顯示且排前面，
/// 剩下的位置給逾期最久的。今天到期超過 3 個時全部顯示、逾期全收。
enum OverdueList {
    static let collapsedLimit = 3

    /// 回傳要顯示的（今天到期在前、再來逾期久的）和收起來的數量。
    static func visible(_ ms: [Milestone], expanded: Bool, now: Date = Date()) -> (shown: [Milestone], hidden: Int) {
        let withDays = ms.compactMap { m in m.overdueDays(now: now).map { (m, $0) } }
        let overdue = withDays.filter { $0.1 > 0 }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.date < $1.0.date }.map(\.0)
        let today = withDays.filter { $0.1 == 0 }.map(\.0).sorted { $0.date < $1.date }
        let room = max(0, collapsedLimit - today.count)
        let keep = expanded ? overdue : Array(overdue.prefix(room))
        return (today + keep, overdue.count - keep.count)
    }

    /// 是否需要「還有 N 個／收起」按鈕。
    static func canCollapse(_ ms: [Milestone], now: Date = Date()) -> Bool {
        visible(ms, expanded: false, now: now).hidden > 0
    }
}

enum ProjectKind: String, CaseIterable, Identifiable {
    case film, course, trip, app, blank
    var id: String { rawValue }

    var name: String {
        switch self {
        case .film: return "拍片"
        case .course: return "課程"
        case .trip: return "旅行"
        case .app: return "App／作品"
        case .blank: return "空白"
        }
    }

    var icon: String {
        switch self {
        case .film: return "emoji:clapper"
        case .course: return "emoji:books"
        case .trip: return "emoji:airplane"
        case .app: return "emoji:laptop"
        case .blank: return "emoji:bookmark_tabs"
        }
    }

    var startLabel: String {
        switch self {
        case .film: return "開拍"
        case .course: return "開始"
        case .trip: return "出發"
        case .app: return "開始"
        case .blank: return "開始"
        }
    }

    var deadlineLabel: String {
        switch self {
        case .film: return "交片"
        case .course: return "交件"
        case .trip: return "回程"
        case .app: return "上線"
        case .blank: return "期限"
        }
    }
}

extension Project {
    var kind: ProjectKind { ProjectKind(rawValue: kindRaw) ?? .blank }

    /// 剛刪掉、還沒從關聯拿掉的里程碑不算（讀到已刪資料會閃退）。
    var liveMilestones: [Milestone] { milestones.filter { !$0.isDeleted && $0.modelContext != nil } }
    var sortedMilestones: [Milestone] { liveMilestones.sorted { $0.date < $1.date } }
    var doneCount: Int { liveMilestones.filter { $0.done }.count }

    var nextMilestone: Milestone? { sortedMilestones.first { !$0.done } }

    var progress: Double {
        let all = liveMilestones
        return all.isEmpty ? 0 : Double(doneCount) / Double(all.count)
    }

    /// 距離期限還有幾天（今天算 0，過了是負數）。
    var daysToDeadline: Int? {
        guard let d = deadline else { return nil }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: d)).day
    }

    /// 逾期提醒：里程碑過期未完成時，顯示在今日頁、時間軸變紅。
    var overdueAlert: Bool {
        get { !overdueMuted }
        set { overdueMuted = !newValue }
    }

    /// 要催的里程碑（逾期或今天到期、未完成）；專案已完成或關掉逾期提醒就不催。
    func dueMilestones(now: Date = Date()) -> [Milestone] {
        guard !finished, overdueAlert else { return [] }
        return liveMilestones.filter { !$0.done && $0.overdueDays(now: now) != nil }
    }

    /// 最近有在寫的程度（給「最近在寫的專案排第一」用）。
    var lastActivity: Date {
        let noteDate = notes.map { $0.updatedAt }.max() ?? createdAt
        return max(noteDate, createdAt)
    }
}
