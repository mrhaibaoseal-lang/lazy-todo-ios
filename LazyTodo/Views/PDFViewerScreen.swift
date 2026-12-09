import SwiftUI
import SwiftData
import PDFKit

/// PDFKit 的檢視器：翻頁、縮放、選字。
struct PDFKitView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.backgroundColor = .black
        v.document = PDFDocument(url: url)
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {}
}

enum PDFImport {
    /// 從「檔案」或「開啟方式」拿到的檔案網址匯入（要先取得存取權）。
    @MainActor
    @discardableResult
    static func importFile(_ url: URL, project: Project? = nil, context: ModelContext) async -> Note? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let title = url.deletingPathExtension().lastPathComponent
        let note = await Capture.savePDF(data, title: title, project: project, allowOCR: true, in: context).note
        WidgetSync.refresh(context)
        await ReviewScheduler.reschedule(context)
        return note
    }
}

/// PDF 筆記的內頁：上面是 PDF，選單可以換抽屜、放進專案、分享原檔。
struct PDFViewerScreen: View {
    @Bindable var note: Note
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]
    @Query private var projects: [Project]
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
                            Menu("抽屜") {
                                ForEach(drawers) { d in
                                    Button { note.drawer = d; save() } label: { IconLabel(title: d.name, ref: d.icon) }
                                }
                                Button { note.drawer = nil; save() } label: { Label("未分類", systemImage: "tray") }
                            }
                            Menu("放進專案") {
                                ForEach(projects.filter { !$0.finished }) { p in
                                    Button { note.project = p; save() } label: { IconLabel(title: p.name, ref: p.icon) }
                                }
                                Button { note.project = nil; save() } label: { Label("不放進專案", systemImage: "xmark") }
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
            .confirmationDialog("刪除這份 PDF？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("刪除", role: .destructive) {
                    if let n = note.pdfFileName { PDFStore.delete(n) }
                    context.delete(note)
                    try? context.save()
                    dismiss()
                }
            }
            .safeAreaInset(edge: .bottom) { infoBar }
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
