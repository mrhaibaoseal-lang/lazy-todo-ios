import SwiftUI
import SwiftData
import PDFKit
import UniformTypeIdentifiers

/// PDFKit 的檢視器：頁面填滿寬度（之前在畫面排好前就算縮放，頁面會變很小、上下一大片黑邊）。
final class FitWidthPDFView: PDFView {
    private var lastWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, abs(bounds.width - lastWidth) > 1 else { return }
        lastWidth = bounds.width
        // 每次寬度改變（第一次顯示、轉向）都重新填滿寬度
        if let page = currentPage ?? document?.page(at: 0) {
            let w = page.bounds(for: displayBox).width
            if w > 0 {
                let fit = (bounds.width - 8) / w
                minScaleFactor = fit * 0.5
                maxScaleFactor = fit * 6
                scaleFactor = fit
            }
        }
    }
}

struct PDFKitView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let v = FitWidthPDFView()
        v.autoScales = false
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.displaysPageBreaks = true
        v.pageBreakMargins = UIEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        v.backgroundColor = UIColor(white: 0.12, alpha: 1)
        v.document = PDFDocument(url: url)
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {}
}

enum PDFImport {
    /// 讀檔：用 NSFileCoordinator，雲端（iCloud／Drive）還沒下載的檔案會先下載再讀。
    static func readData(_ url: URL) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var coordErr: NSError?
            var data: Data?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordErr) { u in
                data = try? Data(contentsOf: u)
            }
            if data == nil { data = try? Data(contentsOf: url) }
            return data
        }.value
    }

    /// 從「檔案」或「開啟方式」拿到的檔案網址匯入。失敗時回傳說得出口的原因。
    @MainActor
    static func importFile(_ url: URL, project: Project? = nil, context: ModelContext) async -> Result<Note, ImportError> {
        guard let data = await readData(url) else {
            return .failure(ImportError("讀不到「\(url.lastPathComponent)」。如果檔案在雲端，請先在「檔案」App 點一下讓它下載完成，再試一次。"))
        }
        let title = url.deletingPathExtension().lastPathComponent
        guard let note = await Capture.savePDF(data, title: title, project: project, allowOCR: true, in: context).note else {
            return .failure(ImportError("「\(url.lastPathComponent)」不是有效的 PDF，或存檔失敗。"))
        }
        WidgetSync.refresh(context)
        await ReviewScheduler.reschedule(context)
        return .success(note)
    }

    /// 匯入選到的檔案：回傳最後一個成功的筆記與錯誤訊息。
    @MainActor
    static func handle(_ urls: [URL], project: Project? = nil, context: ModelContext) async -> (note: Note?, error: String?) {
        if urls.isEmpty { return (nil, "沒有選到檔案。") }
        var last: Note?
        var errors: [String] = []
        for u in urls {
            switch await importFile(u, project: project, context: context) {
            case .success(let n): last = n
            case .failure(let e): errors.append(e.message)
            }
        }
        return (last, errors.isEmpty ? nil : errors.joined(separator: "\n"))
    }
}

/// 檔案選擇器：asCopy 讓系統先把檔案（含 Drive／iCloud 還沒下載的）複製成本機檔再交給我們，
/// 比 SwiftUI 的 fileImporter 穩，不用處理存取權。
struct PDFPicker: UIViewControllerRepresentable {
    var onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf], asCopy: true)
        p.allowsMultipleSelection = true
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(_ onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onPick(urls) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onPick([]) }
    }
}

struct ImportError: Error {
    let message: String
    init(_ m: String) { message = m }
}

/// PDF 筆記的內頁：上面是 PDF，選單可以換抽屜、放進專案、分享原檔。
struct PDFViewerScreen: View {
    @Bindable var note: Note
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]
    @Query private var projects: [Project]
    @State private var showTidy = false
    @State private var handoff: HandoffPayload?
    @State private var ocring = false
    @State private var confirmDelete = false

    private var fileURL: URL? { note.pdfFileName.flatMap { PDFStore.url($0) } }

    var body: some View {
        NavigationStack {
            Group {
                if let u = fileURL, FileManager.default.fileExists(atPath: u.path) {
                    PDFKitView(url: u).ignoresSafeArea(edges: .bottom)
                } else {
                    Text("找不到這份 PDF 檔").foregroundStyle(Theme.secondary)
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(note.headline)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack {
                        if let u = fileURL { ShareLink(item: u) }
                        Menu {
                            Menu {
                                ForEach(drawers) { d in
                                    Button { note.drawer = d; save() } label: { IconLabel(title: d.name, ref: d.icon) }
                                }
                                Button { note.drawer = nil; save() } label: { Label("未分類", systemImage: "tray") }
                            } label: { Label("抽屜", systemImage: "tray.and.arrow.down") }
                            Menu {
                                ForEach(projects.filter { !$0.finished }) { p in
                                    Button { note.project = p; save() } label: { IconLabel(title: p.name, ref: p.icon) }
                                }
                                Button { note.project = nil; save() } label: { Label("不放進專案", systemImage: "xmark") }
                            } label: { Label("放進專案", systemImage: "folder") }
                            Button { handoff = Handoff.payload(note: note) } label: {
                                Label("交給 AI（Gemini／Muse…）", systemImage: "paperplane")
                            }
                            MuseNoteShareMenu(note: note)
                            if AIFeature.noteTidy.isOn {
                                Button { showTidy = true } label: { Label("AI 整理", systemImage: "sparkles") }
                                    .disabled(note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                            Button { runOCR() } label: {
                                Label(ocring ? "辨識中…" : "重新辨識文字", systemImage: "text.viewfinder")
                            }
                            .disabled(ocring)
                            Button(role: .destructive) { confirmDelete = true } label: { Label("刪除", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
            }
            .confirmationDialog("刪除這份 PDF？（30 天內可在 設定 → 最近刪除 救回）", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("刪除", role: .destructive) {
                    let n = note, ctx = context
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        NoteTrash.trash([n], in: ctx)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { infoBar }
            .museNoteShareAlert()
            .sheet(item: $handoff) { HandoffSheet(payload: $0) }
            .sheet(isPresented: $showTidy) {
                // PDF 本身不動：整理結果存成一則新筆記（同專案、同抽屜），標題建議改 PDF 名稱
                NoteTidySheet(text: note.text) { b in
                    let n = Note(text: "AI 整理：" + note.headline)
                    n.blocks = [Block(.h1, text: "AI 整理：" + note.headline), b]
                    n.drawer = note.drawer
                    n.project = note.project
                    context.insert(n)
                    save()
                } onTitle: { t in
                    note.linkTitle = t
                    save()
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var infoBar: some View {
        HStack(spacing: 8) {
            IconView(ref: note.drawer.displayIcon, size: 18)
            Text(note.drawer.displayName)
            if let p = note.project {
                Text("・" + p.name).foregroundStyle(Color.purple)
            }
            Spacer()
            if note.pdfOCRPending || ocring { Text("文字辨識中…").foregroundStyle(.yellow) }
            else { Text("\(note.pdfPages) 頁") }
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Theme.secondary)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func save() {
        note.updatedAt = Date()
        try? context.save()
    }

    private func runOCR() {
        guard let name = note.pdfFileName else { return }
        ocring = true
        Task {
            let body = await PDFStore.ocr(name)
            await MainActor.run {
                if !body.isEmpty {
                    let title = note.text.components(separatedBy: .newlines).first ?? "PDF"
                    note.text = title + "\n" + body
                }
                note.pdfOCRPending = false
                ocring = false
                save()
            }
        }
    }
}
