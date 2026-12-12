import Foundation
import PDFKit
import SwiftData

/// 2026-12-13 救資料：資料庫被別的 App 洗掉，但 App Group 裡的 PDF、照片檔都還在。
/// 第一次打開這一版時，把「沒有任何筆記用到」的 PDF／照片重新做成筆記，放進「救回來的」抽屜。
/// 只新增筆記，不刪、不改任何檔案。
enum OrphanRecovery {
    private static let doneKey = "lazytodo.orphanRecovery.v1"

    @MainActor
    static func runOnce(_ ctx: ModelContext) {
        let ud = UserDefaults.standard
        guard !ud.bool(forKey: doneKey) else { return }
        defer { ud.set(true, forKey: doneKey) }

        let notes = (try? ctx.fetch(FetchDescriptor<Note>())) ?? []
        var used = Set<String>()
        for n in notes {
            used.formUnion(NoteDTO(n).files)
            if let p = n.pdfFileName { used.insert(p) }
        }
        for e in (try? ctx.fetch(FetchDescriptor<Expense>())) ?? [] {
            if let r = e.receiptPhoto { used.insert(r) }
        }

        let fm = FileManager.default
        func files(_ dir: URL?) -> [(name: String, date: Date)] {
            guard let dir, let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
            return names.compactMap { name in
                guard !name.hasPrefix("t_"), !name.hasPrefix("."), !used.contains(name) else { return nil }
                let attrs = try? fm.attributesOfItem(atPath: dir.appendingPathComponent(name).path)
                let date = (attrs?[.creationDate] as? Date) ?? (attrs?[.modificationDate] as? Date) ?? Date()
                return (name, date)
            }.sorted { $0.date < $1.date }
        }

        let pdfs = files(PDFStore.directory).filter { $0.name.lowercased().hasSuffix(".pdf") }
        let photos = files(PhotoStore.directory).filter { $0.name.lowercased().hasSuffix(".jpg") }
        guard !pdfs.isEmpty || !photos.isEmpty else { return }

        let drawers = (try? ctx.fetch(FetchDescriptor<Drawer>())) ?? []
        let drawer = drawers.first { $0.name == "救回來的" } ?? {
            let d = Drawer(name: "救回來的", icon: "emoji:package", colorKey: "orange",
                           sortIndex: (drawers.map(\.sortIndex).max() ?? -1) + 1)
            ctx.insert(d)
            return d
        }()

        let df = DateFormatter()
        df.dateFormat = "M/d HH:mm"

        for f in pdfs {
            guard let url = PDFStore.url(f.name), let doc = PDFDocument(url: url) else { continue }
            let body = PDFStore.extractText(f.name)
            let docTitle = (doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let firstLine = body.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
            let title = [docTitle ?? "", firstLine].first { !$0.isEmpty && $0.count <= 40 } ?? "救回的 PDF \(df.string(from: f.date))"
            let n = Note(text: [title, body].filter { !$0.isEmpty }.joined(separator: "\n"))
            ctx.insert(n)
            n.kindRaw = "pdf"
            n.pdfFileName = f.name
            n.pdfPages = doc.pageCount
            n.pdfOCRPending = body.count < 20 * max(doc.pageCount, 1)
            n.createdAt = f.date
            n.updatedAt = f.date
            n.drawer = drawer
        }

        // 照片：同一天拍／存的放同一則，每則最多 12 張
        let cal = Calendar.current
        let byDay = Dictionary(grouping: photos) { cal.startOfDay(for: $0.date) }
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "M/d"
        for day in byDay.keys.sorted() {
            let items = byDay[day] ?? []
            let chunks = stride(from: 0, to: items.count, by: 12).map { Array(items[$0..<min($0 + 12, items.count)]) }
            for (i, chunk) in chunks.enumerated() {
                let suffix = chunks.count > 1 ? "（\(i + 1)）" : ""
                let n = Note(text: "救回的照片 \(dayFmt.string(from: day))\(suffix)")
                ctx.insert(n)
                n.kindRaw = "photo"
                n.photoFileNames = chunk.map(\.name)
                n.createdAt = chunk.first?.date ?? day
                n.updatedAt = n.createdAt
                n.drawer = drawer
            }
        }
        try? ctx.save()
    }
}
