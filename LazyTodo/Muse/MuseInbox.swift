import Foundation

/// Muse 透過 Worker 收件匣丟進來的一筆（欄位見 muse-bridge/src/core.js 的 validateInboxItem）。
/// 全部選填（除了 id／kind／title），之後 Worker 多加欄位，舊 App 照樣解得開。
struct MuseInboxItem: Codable, Identifiable, Equatable {
    struct MilestoneSpec: Codable, Equatable {
        var title: String
        var date: String
        var tentative: Bool?
    }

    var id: String
    var kind: String
    var title: String
    var body: String?
    var due: String?
    var list: String?
    var drawer: String?
    var project: String?
    var items: [String]?
    var subtasks: [String]?
    var `repeat`: String?
    var flagged: Bool?
    var pinned: Bool?
    var template: String?
    var projectKind: String?
    var start: String?
    var deadline: String?
    var course: String?
    var milestones: [MilestoneSpec]?
    var amount: Double?
    var date: String?
    var category: String?
    // 器材／清單／抽屜
    var group: String?
    var ownership: String?
    var lender: String?
    var rentPerDay: Double?
    var deposit: Double?
    var color: String?
    var keywords: [String]?
    var budget: Double?
    var gearKit: String?
    // 修改動作（kind == "action"）
    var action: String?
    var targetId: String?
    var label: String?
    var archived: Bool?
    var finished: Bool?
    var done: Bool?
    var tentative: Bool?
    // 1.1.0 安全欄位（舊版 Worker 沒有 → 都是 nil）
    /// Worker 認為要先問使用者：delete／batch／rewrite
    var confirm: String?
    /// AI 讀快照時看到的值（App 套用前比對，不一樣＝使用者在手機上改過）
    var expect: [String: String]?
    /// 誰送的：muse／claude
    var source: String?
    // note／checklist 帶 due 時要不要另外建一件待辦（預設要）
    var makeTodo: Bool?
    // 課程專案設定（project_edit）
    var classSlots: String?
    var geminiURL: String?
    var termStart: String?
}

struct MuseInboxResponse: Codable {
    var items: [MuseInboxItem]
}

/// Worker 的日期是台灣牆上時間：YYYY-MM-DD 或 YYYY-MM-DDTHH:mm（不帶時區）。
enum MuseDate {
    static func parse(_ s: String?, calendar: Calendar = .current) -> (date: Date, hasTime: Bool)? {
        guard let s, s.count >= 10 else { return nil }
        let parts = s.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var c = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        var hasTime = false
        if s.count >= 16 {
            let t = s.dropFirst(11).prefix(5).split(separator: ":").compactMap { Int($0) }
            if t.count == 2 { c.hour = t[0]; c.minute = t[1]; hasTime = true }
        }
        guard let d = calendar.date(from: c) else { return nil }
        return (hasTime ? d : calendar.startOfDay(for: d), hasTime)
    }

    static func format(_ d: Date, hasTime: Bool, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        return hasTime ? day + String(format: "T%02d:%02d", c.hour ?? 0, c.minute ?? 0) : day
    }
}

/// 簡單 Markdown → 編輯器區塊（Muse 寫的筆記內容用）。
/// # 大標、## 小標、- / * / • 項目、- [ ] / - [x] 勾選、> 提示框、--- 分隔線、| 表 | 格 |（連續幾行變一個表格）、其他＝文字。
enum MarkdownBlocks {
    static func parse(_ text: String) -> [Block] {
        var out: [Block] = []
        var tableRows: [[String]] = []

        func flushTable() {
            guard !tableRows.isEmpty else { return }
            var b = Block(.table)
            b.rows = tableRows
            out.append(b)
            tableRows = []
        }

        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("|") {
                let cells = line.split(separator: "|", omittingEmptySubsequences: false)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .dropFirst()
                let row = Array(line.hasSuffix("|") ? cells.dropLast() : cells[...])
                // Markdown 表格的分隔列 |---|---|
                if row.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-:".contains($0) } }) { continue }
                if !row.isEmpty { tableRows.append(row) }
                continue
            }
            flushTable()
            if line.isEmpty { continue }

            if line == "---" || line == "***" || line == "___" {
                out.append(Block(.divider))
            } else if line.hasPrefix("## ") || line.hasPrefix("### ") {
                out.append(Block(.h2, text: strip(line.drop(while: { $0 == "#" }))))
            } else if line.hasPrefix("# ") {
                out.append(Block(.h1, text: strip(line.dropFirst(2))))
            } else if let cb = checkbox(line) {
                var b = Block(.todo, text: cb.text)
                b.checked = cb.checked
                out.append(b)
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                out.append(Block(.bullet, text: strip(line.dropFirst(2))))
            } else if line.hasPrefix(">") {
                out.append(Block(.callout, text: strip(line.dropFirst())))
            } else {
                out.append(Block(.text, text: line))
            }
        }
        flushTable()
        return out
    }

    /// 「- [ ] 買牛奶」「[x] 交報告」→ (是否勾了, 文字)
    private static func checkbox(_ line: String) -> (checked: Bool, text: String)? {
        var s = Substring(line)
        if s.hasPrefix("- ") || s.hasPrefix("* ") { s = s.dropFirst(2) }
        guard s.count >= 3, s.hasPrefix("["), s.dropFirst(2).hasPrefix("]") else { return nil }
        let mark = s.dropFirst().first ?? " "
        guard mark == " " || mark == "x" || mark == "X" else { return nil }
        return (mark != " ", strip(s.dropFirst(3)))
    }

    private static func strip<S: StringProtocol>(_ s: S) -> String {
        s.trimmingCharacters(in: .whitespaces)
    }

    /// 清單的一行 → 勾選區塊；「牛奶 65」「SD卡 450 x2」會帶價錢、數量（和購物清單一樣）。
    static func checklistLine(_ raw: String) -> Block {
        var text = raw.trimmingCharacters(in: .whitespaces)
        var checked = false
        if let cb = checkbox(text) { checked = cb.checked; text = cb.text }
        let parsed = MoneyParser.parseLine(text)
        var b = Block(.todo, text: parsed.price != nil && !parsed.title.isEmpty ? parsed.title : text)
        b.checked = checked
        if parsed.price != nil, !parsed.title.isEmpty {
            b.price = parsed.price
            b.qty = parsed.qty
        }
        return b
    }
}
