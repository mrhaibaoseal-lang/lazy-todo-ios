import Foundation

/// AI 回覆（Markdown）→ 筆記區塊。課堂筆記 L4 貼回也用這個。
enum MarkdownImporter {
    static func parse(_ markdown: String) -> [Block] {
        var out: [Block] = []
        var table: [[String]] = []
        var inCode = false

        func flushTable() {
            guard !table.isEmpty else { return }
            var b = Block(.table)
            b.rows = table
            out.append(b)
            table = []
        }

        for raw in markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inCode.toggle(); flushTable(); continue }
            if inCode {
                if !raw.isEmpty { out.append(Block(.text, text: raw)) }
                continue
            }
            // 表格：| a | b |
            if line.hasPrefix("|") || (line.contains("|") && line.filter({ $0 == "|" }).count >= 2 && !table.isEmpty) {
                let cells = line.trimmingCharacters(in: CharacterSet(charactersIn: "|"))
                    .components(separatedBy: "|").map { clean($0.trimmingCharacters(in: .whitespaces)) }
                // 分隔線 |---|:---:|
                if cells.allSatisfy({ $0.range(of: #"^:?-{2,}:?$"#, options: .regularExpression) != nil || $0.isEmpty }) { continue }
                table.append(cells)
                continue
            }
            flushTable()
            if line.isEmpty { continue }
            if line.range(of: #"^(-{3,}|\*{3,}|_{3,})$"#, options: .regularExpression) != nil { out.append(Block(.divider)); continue }

            if let m = strip(line, #"^#\s+"#) { out.append(Block(.h1, text: clean(m))); continue }
            if let m = strip(line, #"^#{2,6}\s+"#) { out.append(Block(.h2, text: clean(m))); continue }
            if let m = strip(line, #"^[-*+•]\s+\[\s\]\s*"#) { out.append(Block(.todo, text: clean(m))); continue }
            if let m = strip(line, #"^[-*+•]\s+\[[xX✓]\]\s*"#) {
                var b = Block(.todo, text: clean(m)); b.checked = true
                out.append(b); continue
            }
            if let m = strip(line, #"^([-*+•・]|\d{1,2}[.)、])\s*"#), !m.isEmpty { out.append(Block(.bullet, text: clean(m))); continue }
            if let m = strip(line, #"^>\s?"#) { out.append(Block(.callout, text: clean(m))); continue }
            var b = Block(.text, text: clean(line))
            // 整行粗體當小標題
            if line.hasPrefix("**"), line.hasSuffix("**"), line.count > 4, !line.dropFirst(2).dropLast(2).contains("**") {
                b.type = .h2
            }
            out.append(b)
        }
        flushTable()
        return out
    }

    private static func strip(_ line: String, _ pattern: String) -> String? {
        guard let r = line.range(of: pattern, options: .regularExpression) else { return nil }
        return String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
    }

    /// 拿掉行內 Markdown：**粗體**、`程式`、[文字](網址) → 文字 網址。
    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"\[([^\]]+)\]\(([^)]+)\)"#, with: "$1 $2", options: .regularExpression)
        for mark in ["**", "__", "`"] { t = t.replacingOccurrences(of: mark, with: "") }
        t = t.replacingOccurrences(of: #"(?<![\w*])\*([^*\n]+)\*(?![\w*])"#, with: "$1", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces)
    }

    /// 看起來像 AI 的回覆嗎（有 Markdown 標題／清單／表格）。
    static func looksLikeAIReply(_ text: String) -> Bool {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        let marks = lines.filter { l in
            l.hasPrefix("#") || l.hasPrefix("- ") || l.hasPrefix("* ") || l.hasPrefix("|") || l.hasPrefix("**")
                || l.range(of: #"^\d{1,2}[.)]\s"#, options: .regularExpression) != nil
        }
        return marks.count >= 2
    }
}

/// C2 貼回：把 AI 回覆分成幾類，各自可關。
struct ReplyPlan: Equatable {
    var blocks: [Block] = []          // 全部內容（原順序）；器材、鏡頭表另外拿出來
    var todos: [TidyTodo] = []        // 有日期的行 → 待辦
    var shotTables: [Block] = []      // 鏡頭表 → 分鏡筆記
    var gear: [String] = []           // 器材 → 器材單

    var checklistCount: Int { blocks.filter { $0.type == .todo }.count }
    var tableCount: Int { blocks.filter { $0.type == .table }.count }
    var restCount: Int { blocks.filter { $0.type != .todo && $0.type != .table && $0.type != .divider }.count }

    static let shotWords = ["鏡號", "鏡頭", "景別", "鏡位", "運鏡", "shot", "Shot", "SHOT"]

    /// gearMode：「問 AI 要帶什麼」回來的，清單行都當器材。
    static func make(_ text: String, gearMode: Bool = false, now: Date = Date()) -> ReplyPlan {
        var p = ReplyPlan()
        var inGear = false
        for b in MarkdownImporter.parse(text) {
            switch b.type {
            case .h1, .h2:
                inGear = b.text.contains("器材")
                if inGear && gearMode { continue }   // 器材清單本身的標題不用留
                p.blocks.append(b)
            case .table:
                let header = (b.rows.first ?? []).joined(separator: " ")
                if shotWords.contains(where: { header.contains($0) }) { p.shotTables.append(b) } else { p.blocks.append(b) }
            case .bullet, .todo:
                if inGear || gearMode {
                    let name = gearName(b.text)
                    if !name.isEmpty { p.gear.append(name) }
                    continue
                }
                fallthrough
            default:
                if [.bullet, .todo, .text].contains(b.type), b.text.count <= 80,
                   DateParser.parse(b.text, now: now, requireDay: true) != nil {
                    p.todos.append(TidyTodo(title: b.text, when: b.text))
                }
                p.blocks.append(b)
            }
        }
        p.todos = NoteTidy.dedupe(p.todos)
        var seen = Set<String>()
        p.gear = p.gear.filter { seen.insert($0.lowercased()).inserted }
        return p
    }

    /// 「Sony A7IV 機身 ×1（主機）」→「Sony A7IV 機身」
    static func gearName(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"[（(][^）)]*[）)]"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s*[x×X＊*]\s*\d+\s*$"#, with: "", options: .regularExpression)
        if let r = t.range(of: #"\s*[：:]|\s[—–-]\s"#, options: .regularExpression) { t = String(t[..<r.lowerBound]) }
        return t.trimmingCharacters(in: .whitespaces)
    }
}
