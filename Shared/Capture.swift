import Foundation
import SwiftData

enum LinkTools {
    static func firstURL(in text: String) -> URL? {
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        let ns = text as NSString
        let m = det.firstMatch(in: text, range: NSRange(location: 0, length: ns.length))
        guard let url = m?.url, let scheme = url.scheme?.lowercased(), scheme.hasPrefix("http") else { return nil }
        return url
    }

    static func sourceName(_ url: URL) -> String {
        let host = (url.host ?? "").lowercased()
        if host.contains("instagram") { return "Instagram" }
        if host.contains("threads") { return "Threads" }
        if host.contains("youtube") || host.contains("youtu.be") { return "YouTube" }
        if host.contains("facebook") || host.contains("fb.com") { return "Facebook" }
        if host.contains("tiktok") { return "TikTok" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// 依關鍵字猜抽屜。猜不到就回 nil（未分類），使用者可以再改。
enum DrawerGuesser {
    static func guess(text: String, url: URL?, drawers: [Drawer]) -> Drawer? {
        let lower = text.lowercased()
        var best: (Drawer, Int)?
        for d in drawers {
            var score = 0
            for k in d.keywords where !k.isEmpty && lower.contains(k.lowercased()) { score += 2 }
            if lower.contains(d.name.lowercased()) { score += 1 }
            if score > 0, score > (best?.1 ?? 0) { best = (d, score) }
        }
        return best?.0
    }
}

struct CaptureOutcome {
    var note: Note?
    var todo: TodoItem?
}

enum Capture {
    /// 把一段文字收進來：存成筆記、猜抽屜；有日期就自動變待辦。
    /// 很短又有日期的句子（例如「週五交報告」）只建待辦，不在筆記牆留一張卡。
    @MainActor
    @discardableResult
    static func save(text: String, in context: ModelContext, now: Date = Date()) -> CaptureOutcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return CaptureOutcome() }

        let drawers = (try? context.fetch(FetchDescriptor<Drawer>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        let url = LinkTools.firstURL(in: trimmed)
        let parsed = DateParser.parse(trimmed, now: now)
        let shortTodoOnly = parsed != nil && url == nil && trimmed.count <= 30 && !trimmed.contains("\n")

        var outcome = CaptureOutcome()

        if !shortTodoOnly {
            let note = Note(text: trimmed)
            context.insert(note)
            if let url {
                note.kindRaw = "url"
                note.urlString = url.absoluteString
                note.sourceName = LinkTools.sourceName(url)
            }
            note.drawer = DrawerGuesser.guess(text: trimmed, url: url, drawers: drawers)
            outcome.note = note
        }

        if let parsed {
            let firstLine = trimmed.components(separatedBy: .newlines).first ?? trimmed
            let title = String(firstLine.prefix(40))
            let todo = TodoItem(title: title, dueDate: parsed.date, hasTime: parsed.hasTime)
            todo.sourceNoteID = outcome.note?.id
            context.insert(todo)
            outcome.todo = todo
            outcome.note?.dueDate = parsed.date
            outcome.note?.convertedToTodo = true
        }

        try? context.save()
        return outcome
    }
}
