import BackgroundTasks
import Foundation
import PDFKit
import SwiftData
import SwiftUI
import UIKit

/// 按需看整篇筆記（Worker 1.3.0 的 lazytodo_read_note）。
///
/// 平常快照只給 AI 每篇前 1000 字、沒有圖。使用者在聊天裡叫 Claude／Muse 看某一篇，AI 會在 Worker 登記「要看這篇」；
/// App 打開（或進背景、背景刷新）時拉 `/api/note-requests`，把那一篇匯出成「文字版 Markdown＋圖片」上傳，
/// Worker 放 7 天後刪掉。使用者在聊天裡說就算放行，預設不用在 App 按同意（設定可改成每次先問）。
@MainActor
final class MuseNoteShare: ObservableObject {
    static let shared = MuseNoteShare()

    enum Key {
        static let allow = "lazytodo.muse.noteShare.allow"
        static let askFirst = "lazytodo.muse.noteShare.askFirst"
        static let locked = "lazytodo.muse.noteShare.locked"
        static let log = "lazytodo.muse.noteShare.log"
    }

    /// 允許 AI 要求看完整筆記（預設開）。
    static var allowed: Bool {
        get { UserDefaults.standard.object(forKey: Key.allow) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Key.allow) }
    }
    /// 每次傳之前先問我（預設關：聊天裡說就算放行）。
    static var askFirst: Bool {
        get { UserDefaults.standard.bool(forKey: Key.askFirst) }
        set { UserDefaults.standard.set(newValue, forKey: Key.askFirst) }
    }
    static func isLocked(_ id: UUID) -> Bool {
        (UserDefaults.standard.stringArray(forKey: Key.locked) ?? []).contains(id.uuidString)
    }
    static func setLocked(_ id: UUID, _ on: Bool) {
        var s = Set(UserDefaults.standard.stringArray(forKey: Key.locked) ?? [])
        if on { s.insert(id.uuidString) } else { s.remove(id.uuidString) }
        UserDefaults.standard.set(Array(s), forKey: Key.locked)
    }

    /// 今日頁顯示用：正在傳哪一篇／剛傳好哪一篇。
    struct Status: Equatable {
        var title: String
        var who: String
        var done: Bool
        var failed: Bool = false
        var at = Date()
    }
    @Published private(set) var status: Status?
    /// 「每次先問我」模式下等使用者按的要求。
    struct Ask: Identifiable, Equatable {
        var id: String { noteID }
        var noteID: String
        var title: String
        var who: String
    }
    @Published private(set) var asks: [Ask] = []
    /// 手動傳完的結果（`.museNoteShareAlert()` 顯示）
    @Published var message: String?
    private var working = false

    /// 傳過的紀錄（設定頁「最近傳給 AI 的筆記」）。
    struct LogRow: Codable, Identifiable, Equatable {
        var id: String { noteID + "@" + String(at.timeIntervalSince1970) }
        var noteID: String
        var title: String
        var who: String
        var at: Date
    }
    static var log: [LogRow] {
        guard let d = UserDefaults.standard.data(forKey: Key.log) else { return [] }
        return (try? JSONDecoder().decode([LogRow].self, from: d)) ?? []
    }
    private static func appendLog(_ r: LogRow) {
        var all = log
        all.insert(r, at: 0)
        all = all.filter { $0.at > Date().addingTimeInterval(-30 * 86400) }
        if all.count > 50 { all = Array(all.prefix(50)) }
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: Key.log)
    }
    static func clearLog() { UserDefaults.standard.removeObject(forKey: Key.log) }

    static func whoName(_ s: String?) -> String {
        switch s {
        case "claude": return "Claude"
        case "muse": return "Muse"
        default: return "AI"
        }
    }

    // MARK: - 處理 AI 的要求

    private struct RequestList: Decodable {
        struct R: Decodable { var noteId: String; var requestedBy: String? }
        var requests: [R]
    }

    /// 同步時呼叫：有 AI 要看的筆記就上傳（或拒絕、或排進「先問我」）。
    func process(context: ModelContext) async {
        guard MuseSync.shared.isConnected, !working else { return }
        working = true
        defer { working = false }
        guard let data = try? await MuseSync.shared.request("GET", "/api/note-requests"),
              let list = try? JSONDecoder().decode(RequestList.self, from: data) else { return }
        for r in list.requests {
            let who = Self.whoName(r.requestedBy)
            guard let uuid = UUID(uuidString: r.noteId), let note = Self.fetch(uuid, context) else {
                await refuse(r.noteId, "金魚腦裡找不到這篇（可能已經刪掉）")
                continue
            }
            if !Self.allowed {
                await refuse(r.noteId, "使用者在金魚腦設定關掉了「允許 AI 要求看完整筆記」")
                continue
            }
            if Self.isLocked(uuid) {
                await refuse(r.noteId, "這篇設定為「不給 AI 看」")
                continue
            }
            if Self.askFirst {
                let a = Ask(noteID: r.noteId, title: note.headline, who: who)
                if !asks.contains(a) { asks.append(a) }
                continue
            }
            await upload(note, who: who, context: context)
        }
    }

    /// 「先問我」卡片：傳／不要。
    func answer(_ ask: Ask, send: Bool, context: ModelContext) async {
        asks.removeAll { $0.noteID == ask.noteID }
        if send, let u = UUID(uuidString: ask.noteID), let note = Self.fetch(u, context) {
            await upload(note, who: ask.who, context: context)
        } else {
            await refuse(ask.noteID, "使用者在金魚腦按了「不要」")
        }
    }

    private func refuse(_ id: String, _ reason: String) async {
        struct B: Encodable { var reason: String }
        _ = try? await MuseSync.shared.request("POST", "/api/note-refuse/\(id)", body: try? JSONEncoder().encode(B(reason: reason)))
    }

    /// 筆記 ⋯「給 AI 看」或處理要求：匯出並上傳。回傳錯誤訊息（nil＝成功）。
    @discardableResult
    func upload(_ note: Note, who: String = "AI", context: ModelContext) async -> String? {
        guard MuseSync.shared.isConnected else { return "還沒連接 Muse／Claude（設定 → Muse 連接）" }
        let title = note.headline.isEmpty ? "筆記" : note.headline
        status = Status(title: title, who: who, done: false)
        let ex = await MuseNoteExport.build(note, context: context)
        let version = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let id = note.id.uuidString
        do {
            for img in ex.images {
                _ = try await MuseSync.shared.request("PUT", "/api/note-content/\(id)/\(version)/\(img.n)",
                                                      body: img.data, contentType: img.mime, timeout: 60)
            }
            struct Img: Encodable { var n: Int; var mime: String; var caption: String }
            struct Manifest: Encodable { var title: String; var updated: String; var markdown: String; var images: [Img] }
            let m = Manifest(title: ex.title, updated: ex.updated, markdown: ex.markdown,
                             images: ex.images.map { Img(n: $0.n, mime: $0.mime, caption: $0.caption) })
            _ = try await MuseSync.shared.request("PUT", "/api/note-content/\(id)/\(version)", body: try JSONEncoder().encode(m))
            status = Status(title: title, who: who, done: true)
            Self.appendLog(LogRow(noteID: id, title: title, who: who, at: Date()))
            return nil
        } catch {
            status = Status(title: title, who: who, done: true, failed: true)
            if let h = error as? MuseSync.HTTPError, h.status == 404 { return "Worker 還是舊版（要 1.3.0 以上）" }
            if let h = error as? MuseSync.HTTPError, h.status == 413 { return "這篇太大了，傳不上去" }
            return "上傳失敗，請稍後再試"
        }
    }

    func clearStatus() { status = nil }

    /// 一鍵清除 Worker 上所有已傳的內容。
    func clearAll() async -> String? {
        do {
            _ = try await MuseSync.shared.request("DELETE", "/api/note-content")
            Self.clearLog()
            return nil
        } catch {
            return "清除失敗，請稍後再試"
        }
    }

    static func fetch(_ id: UUID, _ context: ModelContext) -> Note? {
        var f = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
        f.fetchLimit = 1
        return (try? context.fetch(f))?.first
    }
}

/// 把一篇筆記匯出成「AI 讀得懂的文字＋圖片」。
enum MuseNoteExport {
    struct Pic {
        var n: Int
        var data: Data
        var mime: String
        var caption: String
    }
    struct Result {
        var title: String
        var updated: String
        var markdown: String
        var images: [Pic]
    }

    static let maxImages = 40
    static let maxTotalBytes = 28 * 1024 * 1024
    static let maxPixel: CGFloat = 1568
    /// PDF 最多畫幾頁成圖（Worker 一篇最多 40 張圖；照片等其他圖也算在內，放不下的會在文字裡說明）
    static let pdfPages = 40

    @MainActor
    static func build(_ note: Note, context: ModelContext) async -> Result {
        var w = Writer(context: context)
        let title = note.headline.isEmpty ? "筆記" : note.headline
        var meta: [String] = []
        if let d = note.drawer?.name { meta.append("抽屜：\(d)") }
        if let p = note.project?.name { meta.append("專案：\(p)") }
        if let due = note.dueDate { meta.append("日期：\(MuseDate.format(due, hasTime: false))") }
        if let s = note.sourceName { meta.append("來源：\(s)") }
        meta.append("最後修改：\(MuseDate.format(note.updatedAt, hasTime: true))")
        w.line(meta.joined(separator: "｜"))
        w.line("")
        if let c = note.coverPhoto { await w.photo(c, caption: "封面照片") }

        if note.kindRaw == "pdf" {
            if let u = note.url { w.line("網址：\(u.absoluteString)") }
            let body = note.text.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
            w.line("## PDF（\(note.pdfPages) 頁）")
            if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                w.line("### PDF 文字")
                w.line(body)
            }
            if let name = note.pdfFileName { w.pdf(name) }
        } else if note.hasBlocks {
            await w.blocks(note.blocks, depth: 0)
        } else {
            for name in note.photoFileNames { await w.photo(name, caption: "") }
            let body = note.text.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
            if !body.isEmpty { w.line(body) }
        }
        if let u = note.url, note.kindRaw == "url" { w.line("原網址：\(u.absoluteString)") }
        if w.skipped > 0 { w.line("\n（圖片太多，另外 \(w.skipped) 張沒附，只有文字）") }
        return Result(title: title, updated: MuseDate.format(note.updatedAt, hasTime: true),
                      markdown: w.out.joined(separator: "\n"), images: w.images)
    }

    /// 機位圖用文字描述擺位（座標是 0～1 比例：x 左→右、y 上→下）。
    static func describe(_ plan: CameraPlan) -> [String] {
        func pos(_ x: Double, _ y: Double) -> String {
            let h = x < 1.0 / 3 ? "左" : (x > 2.0 / 3 ? "右" : "")
            let v = y < 1.0 / 3 ? "上" : (y > 2.0 / 3 ? "下" : "")
            if h.isEmpty && v.isEmpty { return "正中間" }
            if v.isEmpty { return h + "邊" }
            if h.isEmpty { return v + "方" }
            return h + v
        }
        func kindName(_ k: String) -> String {
            switch k {
            case "camera": return "攝影機"
            case "actor": return "演員"
            case "light": return "燈"
            case "prop": return "道具"
            case "arrow": return "運動箭頭"
            case "text": return "文字"
            default: return "圖示"
            }
        }
        var out: [String] = []
        for it in plan.items {
            let label = it.label.isEmpty ? "" : "「\(it.label)」"
            let rot = it.kind == "text" ? "" : "，朝向 \(Int(it.rotation.rounded()))°（0°＝朝上，順時針）"
            out.append("- \(kindName(it.kind))\(label)：\(pos(it.x, it.y))（x \(String(format: "%.2f", it.x))，y \(String(format: "%.2f", it.y))）\(rot)")
        }
        if !plan.strokes.isEmpty { out.append("- 手繪線條 \(plan.strokes.count) 條（看圖）") }
        if out.isEmpty { out.append("- （空白）") }
        return out
    }

    @MainActor
    private struct Writer {
        let context: ModelContext
        var out: [String] = []
        var images: [Pic] = []
        var total = 0
        var skipped = 0

        mutating func line(_ s: String) { out.append(s) }

        /// 加一張圖，回傳編號（放不下回 nil）。
        mutating func add(_ data: Data?, mime: String, caption: String) -> Int? {
            guard let data, !data.isEmpty else { return nil }
            guard images.count < maxImages, total + data.count <= maxTotalBytes else { skipped += 1; return nil }
            let n = images.count + 1
            images.append(Pic(n: n, data: data, mime: mime, caption: String(caption.prefix(300))))
            total += data.count
            return n
        }

        static func jpeg(_ img: UIImage) -> Data? {
            let size = img.size
            let longest = max(size.width, size.height)
            guard longest > 0 else { return nil }
            if longest <= maxPixel && img.scale == 1 { return img.jpegData(compressionQuality: 0.8) }
            let k = min(1, maxPixel / (longest * img.scale)) * img.scale
            let target = CGSize(width: (size.width * k).rounded(), height: (size.height * k).rounded())
            let fmt = UIGraphicsImageRendererFormat()
            fmt.scale = 1
            fmt.opaque = true
            let r = UIGraphicsImageRenderer(size: target, format: fmt).image { _ in img.draw(in: CGRect(origin: .zero, size: target)) }
            return r.jpegData(compressionQuality: 0.8)
        }

        mutating func photo(_ name: String, caption: String, ocr: String = "") async {
            guard let url = PhotoStore.fileURL(name), let raw = try? Data(contentsOf: url),
                  let img = PhotoStore.downsample(raw, maxPixel: Int(maxPixel)) else {
                line("[圖片遺失] \(caption)")
                return
            }
            var text = ocr
            if text.isEmpty { text = await OCR.recognize(img) }
            let n = add(img.jpegData(compressionQuality: 0.8), mime: "image/jpeg", caption: caption)
            line("[圖 \(n.map(String.init) ?? "—")]" + (caption.isEmpty ? "" : " \(caption)"))
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { line("> 圖裡的字：" + t.replacingOccurrences(of: "\n", with: "\n> ")) }
        }

        mutating func plan(_ p: CameraPlan, aspect: Double, caption: String) {
            let png = PlanImage.render(p, aspect: aspect)
            let data = png.flatMap { UIImage(data: $0) }.flatMap { Writer.jpeg($0) }
            let n = add(data, mime: "image/jpeg", caption: caption)
            line("[圖 \(n.map(String.init) ?? "—")] \(caption)")
            for l in describe(p) { line(l) }
        }

        mutating func pdf(_ name: String) {
            guard let u = PDFStore.url(name), let doc = PDFDocument(url: u) else { return }
            let count = min(doc.pageCount, pdfPages)
            for i in 0..<count {
                guard let page = doc.page(at: i) else { continue }
                let b = page.bounds(for: .mediaBox)
                let longest = max(b.width, b.height)
                guard longest > 0 else { continue }
                let k = maxPixel / longest
                let img = page.thumbnail(of: CGSize(width: b.width * k, height: b.height * k), for: .mediaBox)
                let n = add(Writer.jpeg(img), mime: "image/jpeg", caption: "PDF 第 \(i + 1) 頁")
                line("[圖 \(n.map(String.init) ?? "—")] PDF 第 \(i + 1) 頁")
            }
            if doc.pageCount > count { line("（PDF 共 \(doc.pageCount) 頁，只附前 \(count) 頁的圖；後面的頁只有上面的 PDF 文字）") }
        }

        mutating func blocks(_ bs: [Block], depth: Int) async {
            let pad = String(repeating: "  ", count: depth)
            for b in bs {
                switch b.type {
                case .h1: line("\n\(pad)# \(b.text)")
                case .h2: line("\n\(pad)## \(b.text)")
                case .text, .action: if !b.text.isEmpty { line(pad + b.text) }
                case .bullet: line("\(pad)- \(b.text)")
                case .todo:
                    var money = ""
                    if let p = b.price { money = "（$\(p)" + (b.qty.map { q in " ×\(q)" } ?? "") + "）" }
                    line("\(pad)- [\(b.checked ? "x" : " ")] \(b.text)" + money)
                case .callout: line("\(pad)> 💡 \(b.text)")
                case .aiSummary:
                    line("\(pad)> ✨ \(b.text)")
                    if !b.body.isEmpty { line(pad + b.body) }
                    for c in b.children { line("\(pad)- [\(c.checked ? "x" : " ")] \(c.text)") }
                case .toggle:
                    line("\(pad)▸ **\(b.text)**")
                    if !b.body.isEmpty { line(pad + b.body) }
                case .table:
                    for (i, row) in b.rows.enumerated() {
                        line(pad + "| " + row.joined(separator: " | ") + " |")
                        if i == 0 { line(pad + "|" + String(repeating: " --- |", count: max(1, row.count))) }
                    }
                case .link: line("\(pad)[\(b.text.isEmpty ? (b.url ?? "連結") : b.text)](\(b.url ?? ""))")
                case .divider: line("\(pad)---")
                case .image:
                    if let n = b.photo { await photo(n, caption: b.text, ocr: b.body) }
                case .icon: break
                case .cameraPlan:
                    if let p = b.plan { plan(p, aspect: 4.0 / 3.0, caption: "機位圖" + (b.text.isEmpty ? "" : "：\(b.text)")) }
                case .storyboard:
                    line("\n\(pad)### 分鏡（\((b.frames ?? []).count) 格）")
                    for (i, f) in (b.frames ?? []).enumerated() {
                        let cap = ["分鏡 \(i + 1)", f.shot, f.caption].filter { !$0.isEmpty }.joined(separator: "・")
                        plan(f.plan, aspect: 16.0 / 9.0, caption: cap)
                    }
                case .subpage:
                    line("\n\(pad)📄 **\(b.text)**（子頁面）")
                    await blocks(b.children, depth: depth + 1)
                case .noteRef:
                    if let id = b.refID, let n = MuseNoteShare.fetch(id, context) {
                        line("\(pad)↪︎ 引用筆記《\(n.headline)》（id \(id.uuidString)，要看內容可再用 lazytodo_read_note）")
                    }
                case .gear:
                    let g = b.gear ?? GearInfo()
                    let state = g.status == "packed" ? "已裝箱" : (g.status == "back" ? "已歸還" : "未準備")
                    let own = g.ownership == "own" ? "" : "・\(GearInfo.ownershipName(g.ownership))\(g.lender.isEmpty ? "" : " " + g.lender)"
                    line("\(pad)- 器材：\(b.text)（\(state)\(own)）")
                case .audio:
                    line("\(pad)🎙 錄音：\(b.text)" + (b.duration.map { "（\(TimeTag.format($0))）" } ?? "") + "（錄音檔不上傳，有逐字稿會在下面）")
                case .scene: line("\n\(pad)### \(b.text)")
                case .character: line("\(pad)**\(b.text)**")
                case .dialogue: line("\(pad)：\(b.text)")
                case .transition: line("\(pad)→ \(b.text)")
                }
            }
        }
    }
}

/// 今日頁：正在傳／剛傳好給 AI 的小卡＋「先問我」模式的確認。
struct MuseNoteShareCard: View {
    @Environment(\.modelContext) private var context
    @ObservedObject private var share = MuseNoteShare.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(share.asks) { a in
                HStack(spacing: 10) {
                    Image(systemName: "eye").foregroundStyle(.orange)
                    Text("\(a.who) 想看《\(a.title)》").font(.subheadline.weight(.semibold)).lineLimit(2)
                    Spacer()
                    Button("不要") { Task { await share.answer(a, send: false, context: context) } }
                        .buttonStyle(.bordered)
                    Button("傳") { Task { await share.answer(a, send: true, context: context) } }
                        .buttonStyle(.borderedProminent).tint(.orange)
                }
            }
            if let s = share.status {
                HStack(spacing: 10) {
                    if s.done {
                        Image(systemName: s.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(s.failed ? .red : .green)
                    } else {
                        ProgressView()
                    }
                    Text(s.failed ? "《\(s.title)》傳給 \(s.who) 失敗" : (s.done ? "已傳《\(s.title)》給 \(s.who)，回聊天說「好了」" : "正在傳《\(s.title)》給 \(s.who)…"))
                        .font(.subheadline)
                        .lineLimit(2)
                    Spacer()
                    if s.done {
                        Button { share.clearStatus() } label: { Image(systemName: "xmark").font(.caption.weight(.bold)) }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    static func visible(_ s: MuseNoteShare) -> Bool { !s.asks.isEmpty || s.status != nil }
}

/// 設定頁「Muse 連接」裡的「AI 看完整筆記」區段。
struct MuseNoteShareSection: View {
    @State private var allow = MuseNoteShare.allowed
    @State private var ask = MuseNoteShare.askFirst
    @State private var log = MuseNoteShare.log
    @State private var message: String?
    @State private var confirmClear = false

    var body: some View {
        Section {
            Toggle("允許 AI 要求看完整筆記", isOn: $allow)
                .onChange(of: allow) { _, v in MuseNoteShare.allowed = v }
                .accessibilityIdentifier("muse.noteShare.allow")
            Toggle("每次傳之前先問我", isOn: $ask)
                .onChange(of: ask) { _, v in MuseNoteShare.askFirst = v }
                .disabled(!allow)
            if !log.isEmpty {
                ForEach(log.prefix(10)) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.title).lineLimit(1)
                        Text("給 \(r.who)・\(r.at.formatted(date: .abbreviated, time: .shortened))・7 天後自動刪")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Button("清除已傳給 AI 的內容", role: .destructive) { confirmClear = true }
        } header: {
            Text("AI 看完整筆記（含圖片）")
        } footer: {
            Text("在 Claude／Muse 聊天裡說「幫我看《某篇》」，AI 就會要那一篇；你打開金魚腦時只上傳那一篇的文字、照片、分鏡、機位圖、PDF 頁面和圖裡的字，7 天後自動刪除。單篇可以在筆記 ⋯ 設成「不給 AI 看」。")
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        }
        .confirmationDialog("清除已傳給 AI 的內容？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                Task {
                    message = await MuseNoteShare.shared.clearAll() ?? "已清除，AI 要再看要重新傳"
                    log = MuseNoteShare.log
                }
            }
        }
    }
}


/// iOS 背景刷新（時間由系統決定、不保證會跑）：看看有沒有 AI 要看的筆記。
@MainActor
enum MuseBackground {
    nonisolated static let id = "com.mrhai.lazytodo.muse.refresh"

    static func schedule() {
        guard MuseSync.shared.isConnected else { return }
        let r = BGAppRefreshTaskRequest(identifier: id)
        r.earliestBeginDate = Date().addingTimeInterval(15 * 60)
        try? BGTaskScheduler.shared.submit(r)
    }
}

/// 「讓 AI 看完整內容」子選單：筆記編輯器、PDF 內頁、筆記牆長按都用這一個。
/// 結果訊息放在 MuseNoteShare.shared.message，畫面掛 `.museNoteShareAlert()` 顯示。
struct MuseNoteShareMenu: View {
    let note: Note
    var beforeUpload: () -> Void = {}
    @Environment(\.modelContext) private var context

    var body: some View {
        if MuseSync.shared.isConnected {
            let locked = MuseNoteShare.isLocked(note.id)
            Menu {
                if !locked {
                    Button {
                        beforeUpload()
                        let n = note, ctx = context
                        Task { await MuseNoteShare.shared.uploadFromMenu(n, context: ctx) }
                    } label: { Label("現在傳給 Claude／Muse 看", systemImage: "arrow.up.circle") }
                }
                Button {
                    MuseNoteShare.setLocked(note.id, !locked)
                } label: {
                    Label(locked ? "允許 AI 看這篇" : "不給 AI 看這篇", systemImage: locked ? "lock.open" : "lock")
                }
            } label: { Label("讓 AI 看完整內容", systemImage: "eye") }
        }
    }
}

extension MuseNoteShare {
    /// 從選單手動傳：結果放 message 給畫面顯示。
    func uploadFromMenu(_ note: Note, context: ModelContext) async {
        let title = note.headline
        let err = await upload(note, context: context)
        message = err ?? "已傳《\(title)》給 Claude／Muse（7 天後自動刪）。回聊天說「好了」或「看我剛剛傳的《\(title)》」。"
    }
}

extension View {
    /// 顯示「現在傳給 Claude／Muse 看」的結果。
    func museNoteShareAlert() -> some View { modifier(MuseNoteShareAlert()) }
}

private struct MuseNoteShareAlert: ViewModifier {
    @ObservedObject private var share = MuseNoteShare.shared
    func body(content: Content) -> some View {
        content.alert(share.message ?? "", isPresented: Binding(get: { share.message != nil }, set: { if !$0 { share.message = nil } })) {
            Button("好") { share.message = nil }
        }
    }
}
