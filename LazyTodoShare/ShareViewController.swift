import UIKit
import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// 分享選單：IG、Threads、網頁、文字、截圖／照片「分享 → 懶人待辦」。
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark

        let model = ShareModel(extensionContext: extensionContext)
        let host = UIHostingController(rootView: ShareView(model: model))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        Task { await model.load() }
    }
}

@MainActor
final class ShareModel: ObservableObject {
    private weak var extensionContext: NSExtensionContext?
    private let context = ModelContext(Persistence.shared)

    @Published var isLoading = true
    @Published var isSaving = false
    @Published var url: URL?
    @Published var sharedText = ""
    @Published var images: [UIImage] = []
    @Published var drawers: [Drawer] = []
    @Published var chosenDrawerID: UUID?
    @Published var projects: [Project] = []
    @Published var chosenProjectID: UUID?
    @Published var userNote = ""

    private var imageDatas: [Data] = []
    private var ocrText = ""

    init(extensionContext: NSExtensionContext?) {
        self.extensionContext = extensionContext
    }

    var chosenDrawer: Drawer? { drawers.first { $0.id == chosenDrawerID } }
    var chosenProject: Project? { projects.first { $0.id == chosenProjectID } }

    // MARK: 讀取分享內容

    func load() async {
        DrawerDefaults.seedIfNeeded(context)
        drawers = (try? context.fetch(FetchDescriptor<Drawer>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []

        projects = ((try? context.fetch(FetchDescriptor<Project>())) ?? [])
            .filter { !$0.finished }
            .sorted { $0.lastActivity > $1.lastActivity }

        let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
        for item in items {
            if let t = item.attributedContentText?.string, !t.isEmpty, sharedText.isEmpty { sharedText = t }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    if let d = await loadData(provider, UTType.image.identifier), imageDatas.count < 4 {
                        imageDatas.append(d)
                        if let thumb = PhotoStore.downsample(d, maxPixel: 600) { images.append(thumb) }
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if url == nil, let u = await loadURL(provider) { url = u }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let s = await loadText(provider), !s.isEmpty { sharedText = s }
                }
            }
        }
        // 文字裡面藏著網址
        if url == nil, let u = LinkTools.firstURL(in: sharedText) { url = u }

        // 照片：先辨識文字，才能猜抽屜
        if let first = imageDatas.first, let img = PhotoStore.downsample(first, maxPixel: 2048) {
            ocrText = await OCR.recognize(img)
        }

        let guessSource = [sharedText, url?.absoluteString ?? "", ocrText].joined(separator: "\n")
        chosenDrawerID = DrawerGuesser.guess(text: guessSource, url: url, drawers: drawers)?.id
        isLoading = false
    }

    private func loadURL(_ p: NSItemProvider) async -> URL? {
        await withCheckedContinuation { cont in
            p.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                if let u = item as? URL { cont.resume(returning: u) }
                else if let s = item as? String { cont.resume(returning: URL(string: s)) }
                else { cont.resume(returning: nil) }
            }
        }
    }

    private func loadText(_ p: NSItemProvider) async -> String? {
        await withCheckedContinuation { cont in
            p.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                cont.resume(returning: item as? String)
            }
        }
    }

    private func loadData(_ p: NSItemProvider, _ type: String) async -> Data? {
        await withCheckedContinuation { cont in
            p.loadItem(forTypeIdentifier: type, options: nil) { item, _ in
                if let u = item as? URL { cont.resume(returning: try? Data(contentsOf: u)) }
                else if let d = item as? Data { cont.resume(returning: d) }
                else if let i = item as? UIImage { cont.resume(returning: i.jpegData(compressionQuality: 0.9)) }
                else { cont.resume(returning: nil) }
            }
        }
    }

    // MARK: 存入

    func save() async {
        isSaving = true
        let drawer = chosenDrawer
        let project = chosenProject
        var parts: [String] = [userNote, sharedText]
        if let u = url, !sharedText.contains(u.absoluteString) { parts.append(u.absoluteString) }
        let text = parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        if !imageDatas.isEmpty {
            let outcome = await Capture.savePhotos(imageDatas, extraText: text, drawer: drawer, in: context)
            if let project, let note = outcome.note {
                note.project = project
                try? context.save()
            }
        } else {
            let outcome = Capture.save(text: text, in: context)
            if let note = outcome.note {
                note.drawer = drawer
                note.project = project
                try? context.save()
                if note.kindRaw == "url" { await Capture.enrich(note, in: context) }
            }
        }
        WidgetSync.refresh(context)
        extensionContext?.completeRequest(returningItems: nil)
    }

    func cancel() {
        extensionContext?.cancelRequest(withError: NSError(domain: "LazyTodoShare", code: 0))
    }
}

struct ShareView: View {
    @ObservedObject var model: ShareModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.isLoading {
                        ProgressView("讀取中…").frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        preview
                        drawerChips
                        projectChips
                        TextField("備註（可不填）", text: $model.userNote, axis: .vertical)
                            .padding(12)
                            .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(18)
            }
            .background(Color(red: 0.03, green: 0.03, blue: 0.04).ignoresSafeArea())
            .navigationTitle("存進懶人待辦")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { model.cancel() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if model.isSaving {
                        ProgressView()
                    } else {
                        Button("存入") { Task { await model.save() } }
                            .fontWeight(.bold)
                            .disabled(model.isLoading)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var preview: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.images.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(model.images.enumerated()), id: \.offset) { _, img in
                            Image(uiImage: img)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 120, height: 120)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
                Text("會自動辨識截圖裡的文字，用來猜抽屜、抓日期。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let u = model.url {
                HStack(spacing: 10) {
                    Image(systemName: "link").foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LinkTools.sourceName(u)).font(.subheadline.weight(.semibold))
                        Text(u.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            if !model.sharedText.isEmpty && model.url?.absoluteString != model.sharedText {
                Text(model.sharedText).font(.footnote).lineLimit(6)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var drawerChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("抽屜（已先猜好，可以改）").font(.footnote).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip("未分類", icon: "sf:tray", color: .gray, selected: model.chosenDrawerID == nil) {
                        model.chosenDrawerID = nil
                    }
                    ForEach(model.drawers) { d in
                        chip(d.name, icon: d.icon, color: DrawerColor.color(for: d.colorKey), selected: model.chosenDrawerID == d.id) {
                            model.chosenDrawerID = d.id
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var projectChips: some View {
        if !model.projects.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("放進專案（選填）").font(.footnote).foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("不放", icon: "sf:xmark", color: .gray, selected: model.chosenProjectID == nil) {
                            model.chosenProjectID = nil
                        }
                        ForEach(model.projects) { p in
                            chip(p.name, icon: p.icon, color: .purple, selected: model.chosenProjectID == p.id) {
                                model.chosenProjectID = p.id
                            }
                        }
                    }
                }
            }
        }
    }

    private func chip(_ title: String, icon: String, color: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                IconView(ref: icon, size: 16)
                Text(title).font(.footnote.weight(.semibold))
            }
            .foregroundStyle(selected ? Color.black : color)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(selected ? color : Color(white: 0.14)))
        }
        .buttonStyle(.plain)
    }
}
