import UIKit
import PDFKit
import SwiftData

/// PDF：存在 App Group 容器的 PDFs 資料夾（分享選單、App 都讀得到）。
/// 檔名 <uuid>.pdf，另存第一頁縮圖 t_<uuid>.jpg。
enum PDFStore {
    static var directory: URL? {
        guard let base = SharedStore.containerURL else { return nil }
        let dir = base.appendingPathComponent("PDFs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func url(_ name: String) -> URL? { directory?.appendingPathComponent(name) }

    /// 存一份 PDF，回傳檔名；不是 PDF 就回 nil。
    static func save(data: Data) -> String? {
        guard let dir = directory, let doc = PDFDocument(data: data), doc.pageCount > 0 else { return nil }
        let name = UUID().uuidString + ".pdf"
        do { try data.write(to: dir.appendingPathComponent(name)) } catch { return nil }
        if let page = doc.page(at: 0) {
            let img = page.thumbnail(of: CGSize(width: 400, height: 560), for: .mediaBox)
            if let jpg = img.jpegData(compressionQuality: 0.8) {
                try? jpg.write(to: dir.appendingPathComponent("t_" + name.replacingOccurrences(of: ".pdf", with: ".jpg")))
            }
        }
        return name
    }

    static func thumbnail(_ name: String) -> UIImage? {
        guard let dir = directory else { return nil }
        let t = "t_" + name.replacingOccurrences(of: ".pdf", with: ".jpg")
        return UIImage(contentsOfFile: dir.appendingPathComponent(t).path)
    }

    static func delete(_ name: String) {
        guard let dir = directory else { return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("t_" + name.replacingOccurrences(of: ".pdf", with: ".jpg")))
    }

    static func pageCount(_ name: String) -> Int {
        guard let u = url(name), let doc = PDFDocument(url: u) else { return 0 }
        return doc.pageCount
    }

    /// 文字層（有文字的 PDF 一下就抽完）。上限 2 萬字，免得筆記太肥。
    static func extractText(_ name: String, limit: Int = 20000) -> String {
        guard let u = url(name), let doc = PDFDocument(url: u) else { return "" }
        var out = ""
        for i in 0..<doc.pageCount {
            if let s = doc.page(at: i)?.string { out += s + "\n" }
            if out.count >= limit { break }
        }
        return String(out.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }

    /// 掃描檔：逐頁轉成圖片再 OCR（最多 30 頁）。
    static func ocr(_ name: String, maxPages: Int = 30, limit: Int = 20000) async -> String {
        guard let u = url(name), let doc = PDFDocument(url: u) else { return "" }
        var out = ""
        for i in 0..<min(doc.pageCount, maxPages) {
            guard let page = doc.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox)
            let scale = 1600 / max(box.width, 1)
            let size = CGSize(width: box.width * scale, height: box.height * scale)
            let img = page.thumbnail(of: size, for: .mediaBox)
            let t = await OCR.recognize(img)
            if !t.isEmpty { out += t + "\n" }
            if out.count >= limit { break }
        }
        return String(out.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
    }
}

extension Capture {
    /// PDF 進來：存檔、抽文字、猜抽屜；文字裡有日期就自動變待辦。
    /// allowOCR 為 false（分享選單記憶體有限）時，掃描檔先標記，等 App 開起來再辨識。
    @MainActor
    @discardableResult
    static func savePDF(_ data: Data, title: String, drawer: Drawer? = nil, project: Project? = nil,
                        allowOCR: Bool, in context: ModelContext) async -> CaptureOutcome {
        guard let name = PDFStore.save(data: data) else { return CaptureOutcome() }
        let pages = PDFStore.pageCount(name)
        var body = PDFStore.extractText(name)
        let scanned = body.count < 20 * max(pages, 1)
        var pending = false
        if scanned {
            if allowOCR { body = await PDFStore.ocr(name) } else { pending = true }
        }

        let drawers = (try? context.fetch(FetchDescriptor<Drawer>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        let note = Note(text: [title, body].filter { !$0.isEmpty }.joined(separator: "\n"))
        context.insert(note)
        note.kindRaw = "pdf"
        note.pdfFileName = name
        note.pdfPages = pages
        note.pdfOCRPending = pending
        note.drawer = drawer ?? DrawerGuesser.guess(text: title + "\n" + String(body.prefix(2000)), url: nil, drawers: drawers)
        note.project = project

        var outcome = CaptureOutcome(note: note, todo: nil)
        outcome.todo = addDateTodo(for: note, title: title, body: body, in: context)
        try? context.save()
        return outcome
    }

    @MainActor
    private static func addDateTodo(for note: Note, title: String, body: String, in context: ModelContext) -> TodoItem? {
        // 劇本、分鏡內文常有「明天」「週五」：只看檔名／標題
        guard let parsed = DateParser.parse(title, requireDay: true) else { return nil }
        let todo = TodoItem(title: String(title.prefix(40)), dueDate: parsed.date, hasTime: parsed.hasTime)
        todo.sourceNoteID = note.id
        context.insert(todo)
        note.dueDate = parsed.date
        note.convertedToTodo = true
        return todo
    }

    /// 把先前在分享選單收進來的掃描檔補做 OCR。
    @MainActor
    static func finishPendingPDFOCR(in context: ModelContext) async {
        let notes = ((try? context.fetch(FetchDescriptor<Note>())) ?? []).filter { $0.kindRaw == "pdf" && $0.pdfOCRPending }
        for n in notes {
            guard let name = n.pdfFileName else { n.pdfOCRPending = false; continue }
            let body = await PDFStore.ocr(name)
            n.pdfOCRPending = false
            if !body.isEmpty {
                let title = n.text.components(separatedBy: .newlines).first ?? "PDF"
                n.text = title + "\n" + body
                if !n.convertedToTodo { _ = addDateTodo(for: n, title: title, body: body, in: context) }
            }
        }
        try? context.save()
    }
}
