import SwiftUI
import SwiftData
import UIKit

/// C1「交給 AI」：要送出去的東西。
struct HandoffPayload: Identifiable {
    let id = UUID()
    var title: String
    var content: String
    var scope: PromptScope
    var noteID: UUID?
    var projectID: UUID?
    var projectName: String = ""
    var projectKind: String = ""
    var shootDate: Date?
    var files: [URL] = []
    var gearMode = false
    var preselect: String?      // 內建提示詞 key
}

/// 記住剛剛交給了誰：30 分鐘內複製回來的 AI 回覆，問要不要放回這則。
struct HandoffRecord: Codable, Equatable {
    var at: Date
    var title: String
    var noteID: UUID?
    var projectID: UUID?
    var gearMode: Bool
    var changeCount: Int          // 我們自己複製提示詞後的剪貼簿編號（這個不算回覆）
    var handledCount: Int? = nil  // 已經處理（或略過）的剪貼簿編號
}

enum Handoff {
    static let key = "lazytodo.ai.handoff"
    static let window: TimeInterval = 30 * 60

    static var last: HandoffRecord? {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(HandoffRecord.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }
    }

    static func record(_ p: HandoffPayload) {
        last = HandoffRecord(at: Date(), title: p.title, noteID: p.noteID, projectID: p.projectID,
                             gearMode: p.gearMode, changeCount: UIPasteboard.general.changeCount)
    }

    /// 有沒有等著貼回的 AI 回覆（不讀剪貼簿內容，避免一直跳「允許貼上」）。
    /// noteID／projectID 給了就只認交給這則（這個專案）的。
    static func pending(noteID: UUID? = nil, projectID: UUID? = nil, now: Date = Date()) -> HandoffRecord? {
        guard let r = last, now.timeIntervalSince(r.at) <= window else { return nil }
        let pb = UIPasteboard.general
        guard pb.hasStrings, pb.changeCount != r.changeCount, pb.changeCount != r.handledCount else { return nil }
        if let noteID, r.noteID != noteID { return nil }
        if let projectID, r.projectID != projectID { return nil }
        return r
    }

    static func markHandled() {
        guard var r = last else { return }
        r.handledCount = UIPasteboard.general.changeCount
        last = r
    }

    /// 檔名「<標題> <M-d>」：照片、PDF 複製一份到暫存資料夾再分享。
    static func exportFiles(title: String, photos: [String], pdf: String?) -> [URL] {
        let f = DateFormatter()
        f.dateFormat = "M-d"
        let safe = title.replacingOccurrences(of: #"[/\\:?*"<>|]"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let base = (safe.isEmpty ? "懶人待辦" : String(safe.prefix(40))) + " " + f.string(from: Date())
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("handoff-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var out: [URL] = []
        if let pdf, let src = PDFStore.url(pdf) {
            let dst = dir.appendingPathComponent(base + ".pdf")
            if (try? FileManager.default.copyItem(at: src, to: dst)) != nil { out.append(dst) }
        }
        for (i, name) in photos.prefix(10).enumerated() {
            guard let img = PhotoStore.load(name), let data = img.jpegData(compressionQuality: 0.9) else { continue }
            let dst = dir.appendingPathComponent(base + (photos.count > 1 ? " \(i + 1)" : "") + ".jpg")
            if (try? data.write(to: dst)) != nil { out.append(dst) }
        }
        return out
    }

    /// 一則筆記要送出去的東西。
    static func payload(note: Note, title: String? = nil, blocks: [Block]? = nil) -> HandoffPayload {
        let bs = blocks ?? note.blocksOrLegacy
        let t = title ?? note.headline
        let body = note.kindRaw == "pdf" ? note.text : bs.filter { $0.type != .aiSummary }.plainText
        let photos = note.photoFileNames + bs.flattened.compactMap(\.photo)
        var p = HandoffPayload(title: t, content: body, scope: note.project?.kind == .course ? .class : .note, noteID: note.id)
        p.projectID = note.project?.id
        p.projectName = note.project?.name ?? ""
        p.projectKind = note.project?.kind.name ?? ""
        p.shootDate = note.project?.startDate
        p.files = exportFiles(title: t, photos: photos, pdf: note.pdfFileName)
        return p
    }

    static func payload(project: Project) -> HandoffPayload {
        var lines: [String] = []
        if let d = project.deadline { lines.append("\(project.deadlineLabel)：\(DateText.md(d))") }
        if let d = project.startDate { lines.append("\(project.startLabel)：\(DateText.md(d))") }
        let ms = project.sortedMilestones
        if !ms.isEmpty {
            lines.append("日期表：")
            lines += ms.map { "- \(DateText.md($0.date)) \($0.title)\($0.done ? "（完成）" : "")" }
        }
        let notes = project.notes.filter { !$0.isGone && !$0.archived }
        if !notes.isEmpty {
            lines.append("筆記：")
            lines += notes.prefix(20).map { "- \($0.headline)" }
        }
        var p = HandoffPayload(title: project.name, content: lines.joined(separator: "\n"),
                               scope: project.kind == .course ? .class : .project, projectID: project.id)
        p.projectName = project.name
        p.projectKind = project.kind.name
        p.shootDate = project.startDate
        return p
    }
}

/// C1 底部半張：選提示詞 → 自動複製「提示詞＋內容」→ 選 App（Gemini／ChatGPT／其他：系統分享選單附原檔）。
struct HandoffSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.modelContext) private var context
    @Query(sort: \PromptTemplate.sortIndex) private var prompts: [PromptTemplate]

    let payload: HandoffPayload

    @State private var chosen: UUID?
    @State private var extra: [String: String] = [:]
    @State private var copied = false
    @State private var share: [Any]?

    private var available: [PromptTemplate] {
        prompts.filter { p in
            p.scope == "all" || p.scope == payload.scope.rawValue
                || (payload.scope == .class && p.scope == "note") || (payload.scope == .note && p.scope == "class")
        }
    }

    private var prompt: PromptTemplate? { available.first { $0.id == chosen } ?? available.first }

    private var filled: String {
        guard let p = prompt else { return payload.content }
        var v: [String: String] = [
            "標題": payload.title, "內容": payload.content, "專案": payload.projectName,
            "日期": DateText.md(Date()), "類型": payload.projectKind.isEmpty ? "影片" : payload.projectKind,
            "拍攝日": payload.shootDate.map(DateText.md) ?? "（還沒定）",
        ]
        for (k, val) in extra { v[k] = val }
        return PromptFill.fill(p.body, values: v)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("提示詞") {
                    ForEach(available) { p in
                        Button { chosen = p.id; copied = false } label: {
                            HStack {
                                Text(p.name).foregroundStyle(.white)
                                Spacer()
                                if prompt?.id == p.id { Image(systemName: "checkmark").foregroundStyle(.orange) }
                            }
                        }
                    }
                    if available.isEmpty { Text("提示詞庫是空的：到 設定 → AI → 提示詞庫 新增").font(.footnote).foregroundStyle(Theme.secondary) }
                }
                if let p = prompt, !PromptFill.askFields(p.body).isEmpty {
                    Section("補一下") {
                        ForEach(PromptFill.askFields(p.body), id: \.self) { k in
                            TextField(k, text: Binding(get: { extra[k] ?? "" }, set: { extra[k] = $0; copied = false }))
                                .keyboardType(k == "人數" ? .numberPad : .default)
                        }
                    }
                }
                Section {
                    Text(filled).font(.caption).foregroundStyle(Theme.secondary).lineLimit(8)
                } header: {
                    Text("會複製這段（貼到 AI 的輸入框）")
                } footer: {
                    if !payload.files.isEmpty { Text("「其他 App」會附上原檔 \(payload.files.count) 個，檔名：\(payload.files.first?.deletingPathExtension().lastPathComponent ?? "")") }
                }
                Section {
                    appButton("Gemini", icon: "sparkle", url: "https://gemini.google.com/app")
                    appButton("ChatGPT", icon: "bubble.left.and.text.bubble.right", url: "https://chatgpt.com/")
                    Button {
                        copy()
                        share = [filled] + payload.files
                    } label: {
                        Label("Muse／其他 App（附原檔）", systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("handoff.share")
                } header: {
                    Text("交給")
                } footer: {
                    Text(copied ? "已複製。AI 回覆後在那邊按「複製」，回來懶人待辦會問你要不要放回「\(payload.title)」。" : "按下去會先自動複製上面那段。")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("交給 AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("關閉") { dismiss() } } }
            .sheet(isPresented: Binding(get: { share != nil }, set: { if !$0 { share = nil } })) {
                ActivityView(items: share ?? [])
            }
            .onAppear {
                PromptDefaults.seedIfNeeded(context)
                if chosen == nil, let k = payload.preselect { chosen = prompts.first { $0.builtinKey == k }?.id }
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private func copy() {
        UIPasteboard.general.string = filled
        Handoff.record(payload)
        copied = true
    }

    private func appButton(_ name: String, icon: String, url: String) -> some View {
        Button {
            copy()
            if let u = URL(string: url) { openURL(u) }
        } label: {
            Label(name, systemImage: icon)
        }
        .accessibilityIdentifier("handoff.\(name)")
    }
}
