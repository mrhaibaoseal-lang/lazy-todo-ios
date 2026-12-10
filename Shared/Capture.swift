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
        if let slug = AppSource.slug(for: url) { return AppSource.name(forSlug: slug) }
        let host = (url.host ?? "").lowercased()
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

    /// 關鍵字有把握嗎：有命中，而且第一名沒有和別的抽屜同分。
    static func isConfident(text: String, drawers: [Drawer]) -> Bool {
        let lower = text.lowercased()
        let scores = drawers.map { d -> Int in
            var score = 0
            for k in d.keywords where !k.isEmpty && lower.contains(k.lowercased()) { score += 2 }
            if lower.contains(d.name.lowercased()) { score += 1 }
            return score
        }.sorted(by: >)
        guard let top = scores.first, top > 0 else { return false }
        return scores.count < 2 || scores[1] < top
    }

    /// 模型回的名稱對回抽屜名稱（完全相同優先，其次包含關係）；「都不像」回 nil。
    static func match(_ name: String, in names: [String]) -> String? {
        let n = name.trimmingCharacters(in: CharacterSet(charactersIn: " 「」『』\"'。.\n"))
        guard !n.isEmpty, !n.contains("都不像") else { return nil }
        return names.first { $0 == n } ?? names.first { n.contains($0) || $0.contains(n) }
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
        // 重複／#清單／! 只在短句裡解析，長文字維持只看日期（避免長筆記裡的「每天」誤變待辦）
        let isShort = trimmed.count <= 30 && !trimmed.contains("\n")
        let smart: TodoInput.Result = {
            if isShort { return TodoInput.parse(trimmed, now: now) }
            // 長文字只看第一行有沒有日期（內文裡的「明天」多半是在描述事情，不是要排待辦）
            let firstLine = trimmed.components(separatedBy: .newlines).first ?? trimmed
            let p = DateParser.parse(firstLine, now: now, requireDay: true)
            return TodoInput.Result(title: trimmed, date: p?.date, hasTime: p?.hasTime ?? false, rule: RepeatRule(), listName: nil, flagged: false)
        }()
        let parsed: ParsedDate? = smart.date.map { ParsedDate(date: $0, hasTime: smart.hasTime) }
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
            let title = outcome.note == nil ? smart.title : String(TodoInput.parse(firstLine, now: now).title.prefix(40))
            let todo = TodoItem(title: String(title.prefix(40)), dueDate: parsed.date, hasTime: parsed.hasTime)
            todo.sourceNoteID = outcome.note?.id
            todo.rule = smart.rule
            todo.isFlagged = smart.flagged
            if let n = smart.listName {
                let lists = (try? context.fetch(FetchDescriptor<TodoList>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
                todo.list = lists.first { $0.name == n } ?? lists.first { $0.name.contains(n) || n.contains($0.name) }
            }
            context.insert(todo)
            outcome.todo = todo
            outcome.note?.dueDate = parsed.date
            outcome.note?.convertedToTodo = true
        }

        try? context.save()
        return outcome
    }
}

extension Capture {
    /// 網址筆記：補上網頁標題和縮圖（抓不到就算了）。
    @MainActor
    static func enrich(_ note: Note, in context: ModelContext) async {
        guard let url = note.url else { return }
        let meta = await LinkMeta.fetch(url)
        if let t = meta.title, !t.isEmpty, t.lowercased() != "instagram" { note.linkTitle = t }
        if let d = meta.image, note.photoFileNames.isEmpty, let name = PhotoStore.save(data: d) {
            note.photoFileNames = [name]
        }
        try? context.save()
    }

    /// 照片（截圖）進來：存檔、辨識文字、用文字猜抽屜；文字裡有日期就自動變待辦。最多 4 張。
    @MainActor
    @discardableResult
    static func savePhotos(_ datas: [Data], extraText: String = "", drawer: Drawer? = nil, in context: ModelContext) async -> CaptureOutcome {
        var names: [String] = []
        var ocrParts: [String] = []
        for d in datas.prefix(4) {
            guard let name = PhotoStore.save(data: d) else { continue }
            names.append(name)
            if let img = PhotoStore.load(name) {
                let t = await OCR.recognize(img)
                if !t.isEmpty { ocrParts.append(t) }
            }
        }
        guard !names.isEmpty else { return CaptureOutcome() }

        let text = ([extraText] + ocrParts)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        let drawers = (try? context.fetch(FetchDescriptor<Drawer>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        let note = Note(text: text)
        context.insert(note)
        note.kindRaw = "photo"
        note.photoFileNames = names
        note.drawer = drawer ?? DrawerGuesser.guess(text: text, url: nil, drawers: drawers)

        var outcome = CaptureOutcome(note: note, todo: nil)
        // 截圖的狀態列時間（例如 4:26）不算；一定要有日期。
        // LINE 等聊天截圖單獨一行的「今天」「昨天」是畫面標籤，不算；已經過去的日期（聊天的日期分隔線）也不建待辦。
        let labels: Set<String> = ["今天", "昨天", "今日", "Today", "Yesterday"]
        let dateText = text.components(separatedBy: .newlines)
            .filter { !labels.contains($0.trimmingCharacters(in: .whitespaces)) }
            .joined(separator: "\n")
        if let parsed = DateParser.parse(dateText, requireDay: true),
           parsed.date >= Calendar.current.startOfDay(for: Date()) {
            let first = text.components(separatedBy: .newlines).first ?? "照片"
            let todo = TodoItem(title: String(first.prefix(40)), dueDate: parsed.date, hasTime: parsed.hasTime)
            todo.sourceNoteID = note.id
            context.insert(todo)
            note.dueDate = parsed.date
            note.convertedToTodo = true
            outcome.todo = todo
        }
        try? context.save()
        return outcome
    }
}
