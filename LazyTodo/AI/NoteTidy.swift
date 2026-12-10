import Foundation
import SwiftData

/// B2 筆記 AI 整理：三行摘要／抓出待辦／整理成條列／取標題／改成正式語氣。
/// 結果放在筆記最上方的 `.aiSummary` 區塊（可收起、可刪；原文不動）。
enum TidyMode: String, CaseIterable, Identifiable {
    case summary, todos, bullets, title, formal
    var id: String { rawValue }

    var name: String {
        switch self {
        case .summary: return "三行摘要"
        case .todos: return "抓出待辦"
        case .bullets: return "整理成條列"
        case .title: return "取標題"
        case .formal: return "改成正式語氣"
        }
    }

    var icon: String {
        switch self {
        case .summary: return "text.alignleft"
        case .todos: return "checklist"
        case .bullets: return "list.bullet"
        case .title: return "textformat"
        case .formal: return "envelope"
        }
    }
}

/// 抓出來的一件待辦（日期留原文，交給 DateParser）。
struct TidyTodo: Equatable {
    var title: String
    var when: String?
}

struct TidyResult: Equatable {
    var mode: TidyMode
    var lines: [String] = []       // 摘要／條列每一行；正式語氣是整段（一個元素）
    var todos: [TidyTodo] = []
    var title: String = ""
    var byAI = true
}

enum NoteTidy {
    /// 長筆記先切段（每段約 1,500 字），每段各做，再合併。
    static func run(_ text: String, mode: TidyMode, engine: AIEngine) async throws -> TidyResult {
        let parts = LocalAI.chunks(text)
        guard !parts.isEmpty else { return TidyResult(mode: mode) }
        var r = TidyResult(mode: mode)
        switch mode {
        case .summary:
            var lines: [String] = []
            for p in parts { lines += try await engine.tidy(p, mode: .summary).lines }
            if parts.count > 1 {
                lines = try await engine.tidy(lines.joined(separator: "\n"), mode: .summary).lines
            }
            r.lines = Array(lines.prefix(3))
        case .bullets:
            for p in parts { r.lines += try await engine.tidy(p, mode: .bullets).lines }
        case .todos:
            for p in parts { r.todos += try await engine.tidy(p, mode: .todos).todos }
            r.todos = dedupe(r.todos)
        case .title:
            r.title = try await engine.tidy(parts[0], mode: .title).title
        case .formal:
            var out: [String] = []
            for p in parts { out += try await engine.tidy(p, mode: .formal).lines }
            r.lines = [out.joined(separator: "\n\n")]
        }
        r.lines = r.lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return r
    }

    /// 模型不可用：只能「抓出有日期的句子」當待辦。
    static func ruleTodos(_ text: String, now: Date = Date()) -> TidyResult {
        let sentences = text.replacingOccurrences(of: #"[。！？!?；;\n]"#, with: "\n", options: .regularExpression)
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.count <= 60 }
        let todos = sentences.filter { DateParser.parse($0, now: now, requireDay: true) != nil }
            .map { TidyTodo(title: $0, when: $0) }
        return TidyResult(mode: .todos, todos: dedupe(todos), byAI: false)
    }

    static func dedupe(_ todos: [TidyTodo]) -> [TidyTodo] {
        var seen = Set<String>()
        return todos.filter { t in
            let k = t.title.trimmingCharacters(in: .whitespaces)
            guard !k.isEmpty, !seen.contains(k) else { return false }
            seen.insert(k)
            return true
        }
    }

    /// 結果 → 放在筆記最上面的 `.aiSummary` 區塊。待辦放在 children（checked＝已加入待辦，url＝日期原文）。
    static func block(_ r: TidyResult) -> Block {
        var b = Block(.aiSummary, text: "AI 整理・" + r.mode.name)
        switch r.mode {
        case .bullets:
            b.body = r.lines.map { "• " + $0 }.joined(separator: "\n")
        case .todos:
            b.children = r.todos.map { t in
                var c = Block(.bullet, text: t.title)   // 不用 .todo：避免被購物清單／待辦進度當成清單行
                c.url = t.when    // 日期原文，加入待辦時給 DateParser
                return c
            }
            if r.todos.isEmpty { b.body = "沒找到要做的事" }
        default:
            b.body = r.lines.joined(separator: "\n")
        }
        return b
    }

    /// 「加入待辦」：日期走 DateParser（先看抓到的日期原文，再看標題）。
    @MainActor
    @discardableResult
    static func addTodo(_ child: Block, noteID: UUID?, in ctx: ModelContext, now: Date = Date()) -> TodoItem? {
        let title = child.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let parsed = (child.url.flatMap { DateParser.parse($0, now: now) }) ?? DateParser.parse(title, now: now)
        let t = TodoItem(title: String(title.prefix(80)), dueDate: parsed?.date, hasTime: parsed?.hasTime ?? false)
        t.sourceNoteID = noteID
        ctx.insert(t)
        try? ctx.save()
        return t
    }
}
