import Foundation
import SwiftData

enum BlockType: String, Codable, CaseIterable {
    case h1, h2, text, todo, bullet, toggle, callout, table, link, subpage, noteRef, divider, image, icon, cameraPlan, storyboard
    case gear                     // 器材單一行
    case aiSummary                // AI 整理結果（放筆記最上面；body＝內容，children＝抓到的待辦）
    case audio                    // 課堂錄音（url＝App Group Audio/ 裡的檔名；audioMarks＝簡報／重點的時間）
    case scene, action, character, dialogue, transition
}

/// 編輯器的一個區塊。
struct Block: Codable, Identifiable, Equatable {
    var id = UUID()
    var type: BlockType = .text
    var text = ""
    var body = ""                 // 收合段落的內容
    var checked = false
    var collapsed = false
    var children: [Block] = []    // 子頁面內容（只開一層）
    var rows: [[String]] = []     // 表格
    var refID: UUID? = nil        // 引用的筆記
    var refMode = "sync"          // link / sync
    var url: String? = nil
    var photo: String? = nil      // 圖片區塊的檔名
    var plan: CameraPlan? = nil   // 機位圖
    var frames: [StoryFrame]? = nil   // 分鏡格
    var icon: String? = nil           // 子頁面圖示
    var projectID: UUID? = nil        // 這一行已經轉成專案
    var bold: Bool? = nil             // 粗體
    var colorKey: String? = nil       // 文字顏色（DrawerColor）
    var highlight: Bool? = nil        // 螢光底
    var iconSize: Int? = nil          // 內建圖示區塊大小：0 小、1 中（預設）、2 大
    // 購物清單／記帳（都是選填，舊資料照讀）
    var price: Int? = nil             // 單價（新台幣元）
    var qty: Int? = nil               // 數量
    var expenseID: UUID? = nil        // 勾掉後記的那筆支出
    var categoryKey: String? = nil    // 支出分類（ExpenseCategory）
    var gear: GearInfo? = nil         // 器材單一行（.gear 區塊）
    // 課堂錄音（.audio 區塊）
    var audioMarks: [ClassMark]? = nil
    var duration: Double? = nil       // 秒
    var week: Int? = nil              // 學期第幾週（檔名用）

    init(_ type: BlockType = .text, text: String = "") {
        self.type = type
        self.text = text
    }

    /// 複製一份（全部換新 id）。
    func fresh() -> Block {
        var b = self
        b.id = UUID()
        b.children = children.map { $0.fresh() }
        // 複製出來的那行還沒買／還沒借，不連到原本的支出、待辦
        b.expenseID = nil
        if var g = b.gear {
            g.expenseID = nil; g.depositExpenseID = nil; g.todoID = nil
            g.status = "need"; g.returned = false
            b.gear = g
        }
        return b
    }
}

extension Array where Element == Block {
    var plainText: String {
        let parts: [String] = compactMap { b in
            switch b.type {
            case .divider, .noteRef, .icon, .audio:
                return nil
            case .image:
                return [b.text, b.body].filter { !$0.isEmpty }.joined(separator: "\n")
            case .table:
                return b.rows.map { $0.joined(separator: " | ") }.joined(separator: "\n")
            case .toggle, .aiSummary:
                return [b.text, b.body].filter { !$0.isEmpty }.joined(separator: "\n")
            case .link:
                return [b.text, b.url ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
            case .storyboard:
                return (b.frames ?? []).enumerated().compactMap { i, f in
                    f.caption.isEmpty ? nil : "分鏡 \(i + 1)：\(f.caption)"
                }.joined(separator: "\n")
            case .subpage:
                return [b.text, b.children.plainText].filter { !$0.isEmpty }.joined(separator: "\n")
            default:
                return b.text
            }
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    var todoProgress: (done: Int, total: Int) {
        let todos = filter { $0.type == .todo }
        return (todos.filter { $0.checked }.count, todos.count)
    }
}

extension Note {
    var blocks: [Block] {
        get {
            guard let d = blocksData else { return [] }
            return (try? JSONDecoder().decode([Block].self, from: d)) ?? []
        }
        set { blocksData = try? JSONEncoder().encode(newValue) }
    }

    var hasBlocks: Bool { blocksData != nil }

    /// 只有標題、內容還是空的範本（例如日期表「開始寫」先建好的劇本／分鏡）。
    var isEmptyPlaceholder: Bool {
        guard kindRaw == "text", photoFileNames.isEmpty, coverPhoto == nil else { return false }
        let bs = blocksOrLegacy
        if !bs.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // 只剩範本自帶的標題也算空
            let real = bs.filter { ![.h1, .h2].contains($0.type) && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
            if !real.isEmpty { return false }
        }
        return !bs.contains { b in
            b.photo != nil || b.type == .icon || b.type == .audio
            || !(b.plan?.items.isEmpty ?? true) || !(b.plan?.strokes.isEmpty ?? true)
            || (b.frames ?? []).contains { !$0.plan.items.isEmpty || !$0.plan.strokes.isEmpty || !$0.caption.isEmpty }
            || !b.children.isEmpty || b.refID != nil || !b.rows.flatMap { $0 }.allSatisfy { $0.isEmpty }
        }
    }

    /// 沒有區塊的舊筆記，把內文轉成文字區塊。
    var blocksOrLegacy: [Block] {
        if hasBlocks { return blocks }
        return bodyText.components(separatedBy: "\n").filter { !$0.isEmpty }.map { Block(.text, text: $0) }
    }
}

enum ReferenceIndex {
    /// 哪些筆記引用了這則筆記。
    static func referencing(_ note: Note, in notes: [Note]) -> [Note] {
        notes.filter { $0.id != note.id && $0.hasBlocks && contains($0.blocks, note.id) }
    }

    private static func contains(_ blocks: [Block], _ id: UUID) -> Bool {
        blocks.contains { ($0.type == .noteRef && $0.refID == id) || contains($0.children, id) }
    }
}

/// 範本：新增筆記時先選。
struct NoteTemplate: Identifiable {
    let id: String
    let name: String
    let icon: String
    let summary: String
    let drawerNames: [String]      // 在這些抽屜新增時會被推薦
    var isScript = false
    var isUser = false
    let make: () -> [Block]

    static let all: [NoteTemplate] = [
        NoteTemplate(id: "shoot", name: "拍片企劃", icon: "emoji:clapper", summary: "拍攝日期、器材單、機位、分鏡",
                     drawerNames: ["拍片"]) {
            [Block(.h2, text: "拍攝日期"), Block(.text),
             Block(.h2, text: "器材單"), Block.gearLine(), Block.gearLine(), Block.gearLine(),
             Block(.h2, text: "機位與分鏡"), Block(.text)]
        },
        NoteTemplate(id: "gear", name: "器材單", icon: "emoji:movie_camera", summary: "要帶／已裝箱／帶回，借租押金自動記帳",
                     drawerNames: ["拍片"]) {
            [Block.gearLine(), Block.gearLine(), Block.gearLine()]
        },
        NoteTemplate(id: "script", name: "劇本", icon: "emoji:memo", summary: "場景、動作、角色、對白，按 Enter 自動換格式",
                     drawerNames: ["拍片"], isScript: true) {
            [Block(.scene)]
        },
        NoteTemplate(id: "storyboard", name: "分鏡", icon: "emoji:film_frames", summary: "一格一格畫出來，標鏡頭大小",
                     drawerNames: ["拍片"]) {
            var b = Block(.storyboard)
            b.frames = (0..<3).map { _ in StoryFrame() }
            return [b]
        },
        NoteTemplate(id: "camera", name: "機位圖", icon: "emoji:movie_camera", summary: "畫攝影機、演員、燈的位置與運鏡",
                     drawerNames: ["拍片"]) {
            var b = Block(.cameraPlan)
            b.plan = CameraPlan()
            return [Block(.h2, text: "場景"), Block(.text), b, Block(.h2, text: "備註"), Block(.text)]
        },
        NoteTemplate(id: "meeting", name: "會議記錄", icon: "emoji:briefcase", summary: "日期與參加者、討論、決議、待辦",
                     drawerNames: []) {
            [Block(.h2, text: "日期與參加者"), Block(.text),
             Block(.h2, text: "討論"), Block(.bullet), Block(.bullet),
             Block(.h2, text: "決議"), Block(.text),
             Block(.h2, text: "待辦"), Block(.todo)]
        },
        NoteTemplate(id: "exam", name: "考試筆記", icon: "emoji:pencil", summary: "範圍、重點、待複習",
                     drawerNames: ["期限"]) {
            [Block(.h2, text: "考試範圍"), Block(.text),
             Block(.h2, text: "重點"), Block(.bullet), Block(.bullet),
             Block(.h2, text: "待複習"), Block(.todo), Block(.todo)]
        },
        NoteTemplate(id: "class", name: "課堂筆記", icon: "emoji:books", summary: "科目、日期、重點、考試範圍",
                     drawerNames: ["期限"]) {
            [Block(.h2, text: "科目"), Block(.text),
             Block(.h2, text: "日期"), Block(.text),
             Block(.h2, text: "重點"), Block(.bullet), Block(.bullet),
             Block(.h2, text: "考試範圍"), Block(.text)]
        },
        NoteTemplate(id: "idea", name: "點子整理", icon: "emoji:light_bulb", summary: "一句話、為什麼、下一步",
                     drawerNames: ["靈感", "技巧", "草稿"]) {
            [Block(.h2, text: "一句話"), Block(.text),
             Block(.h2, text: "為什麼"), Block(.text),
             Block(.h2, text: "下一步"), Block(.todo)]
        },
        NoteTemplate(id: "list", name: "清單", icon: "emoji:shopping_bags", summary: "圓形勾選，附進度",
                     drawerNames: ["要買", "想去想吃"]) {
            [Block(.todo), Block(.todo), Block(.todo)]
        },
        NoteTemplate(id: "blank", name: "空白", icon: "emoji:bookmark_tabs", summary: "直接開始寫",
                     drawerNames: []) {
            [Block(.text)]
        },
    ]
}

// MARK: - 機位圖

/// 機位圖上的一個圖示（座標都是 0～1 的比例，所以大小怎麼變都對得上）。
struct PlanItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: String          // camera / actor / light / prop / arrow / text
    var x: Double
    var y: Double
    var rotation: Double = 0  // 度
    var label: String = ""
    var icon: String? = nil   // 自訂道具的圖示（kind == custom）
}

struct PlanStroke: Codable, Equatable {
    var points: [[Double]]    // [[x, y], ...]
    var colorKey: String
}

struct CameraPlan: Codable, Equatable {
    var items: [PlanItem] = []
    var strokes: [PlanStroke] = []
}

/// 分鏡格：每格一張草圖（用機位圖畫板畫）＋說明＋鏡頭大小。
struct StoryFrame: Codable, Identifiable, Equatable {
    var id = UUID()
    var plan = CameraPlan()
    var caption = ""
    var shot = ""
}

enum ShotSize {
    static let all = ["大遠景", "遠景", "全景", "中景", "近景", "特寫", "大特寫"]
}

extension NoteTemplate {
    /// 依 id 找範本：內建的，或使用者自己存的（id 以 u- 開頭）。
    static func resolve(_ id: String?, user: [UserTemplate]) -> NoteTemplate? {
        guard let id else { return nil }
        if let t = all.first(where: { $0.id == id }) { return t }
        guard id.hasPrefix("u-"), let u = user.first(where: { "u-\($0.id.uuidString)" == id }) else { return nil }
        return NoteTemplate(id: id, name: u.name, icon: u.icon, summary: u.summary,
                            drawerNames: u.drawerName.map { [$0] } ?? [], isScript: u.isScript, isUser: true) {
            u.blocks.map { $0.fresh() }
        }
    }
}

extension Array where Element == Block {
    /// 依 id 找區塊（含子頁面裡的）。
    func find(_ id: UUID) -> Block? {
        for b in self {
            if b.id == id { return b }
            if let c = b.children.find(id) { return c }
        }
        return nil
    }

    /// 依 id 改區塊（含子頁面裡的）；找到回傳 true。
    @discardableResult
    mutating func mutate(_ id: UUID, _ change: (inout Block) -> Void) -> Bool {
        for i in indices {
            if self[i].id == id { change(&self[i]); return true }
            if self[i].children.mutate(id, change) { return true }
        }
        return false
    }

    /// 攤平（含子頁面裡的）。
    var flattened: [Block] { flatMap { [$0] + $0.children.flattened } }
}

extension Block {
    /// 器材單的空白一行。
    static func gearLine(_ name: String = "") -> Block {
        var b = Block(.gear, text: name)
        b.gear = GearInfo()
        return b
    }
}
