import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// 共用的圖示挑選器：圖示庫／App／上傳／自己畫。選好後把 IconRef 字串交給 onPick。
struct IconPickerSheet: View {
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var segment = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("來源", selection: $segment) {
                    Text("圖示庫").tag(0)
                    Text("App").tag(1)
                    Text("上傳").tag(2)
                    Text("自己畫").tag(3)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                Group {
                    switch segment {
                    case 0: EmojiLibraryView(pick: choose)
                    case 1: AppLibraryView(pick: choose)
                    case 2: UploadIconView(pick: choose)
                    default: DrawIconView(pick: choose)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("選圖示")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
    }

    private func choose(_ ref: String) {
        onPick(ref)
        dismiss()
    }
}

// MARK: - 圖示庫

struct EmojiLibraryView: View {
    var pick: (String) -> Void
    @State private var query = ""

    private var filtered: [EmojiInfo] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return IconCatalog.emoji }
        return IconCatalog.emoji.filter {
            $0.name.lowercased().contains(q) || $0.keywords.lowercased().contains(q) || $0.slug.contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary)
                TextField("搜尋圖示，例如「咖啡」", text: $query)
            }
            .padding(10)
            .background(Theme.card, in: Capsule())
            .padding(.horizontal, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(IconCatalog.categories, id: \.self) { cat in
                        let items = filtered.filter { $0.category == cat }
                        if !items.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(cat).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 12) {
                                    ForEach(items) { e in
                                        Button { pick(e.ref) } label: {
                                            VStack(spacing: 4) {
                                                IconView(ref: e.ref, size: 48)
                                                Text(e.name).font(.system(size: 10)).foregroundStyle(Theme.secondary).lineLimit(1)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
    }
}

// MARK: - 常用 App

struct AppLibraryView: View {
    var pick: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 16) {
                    ForEach(IconCatalog.apps) { a in
                        Button { pick(a.ref) } label: {
                            VStack(spacing: 5) {
                                IconView(ref: a.ref, size: 56)
                                Text(a.name).font(.system(size: 10)).foregroundStyle(Theme.secondary).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("圖形來自 Simple Icons（CC0）。商標屬於各公司，這裡只用來標示內容來源或當你自己的抽屜圖示。")
                    .font(.caption2)
                    .foregroundStyle(Theme.tertiary)
                    .padding(.top, 8)
            }
            .padding(16)
        }
    }
}

// MARK: - 上傳（相簿／相機／檔案），預設自動去背

struct UploadIconView: View {
    var pick: (String) -> Void

    @State private var item: PhotosPickerItem?
    @State private var original: UIImage?
    @State private var result: UIImage?
    @State private var cutout = true
    @State private var working = false
    @State private var cutoutFailed = false
    @State private var showCamera = false
    @State private var showFiles = false

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.card)
                if let result {
                    Image(uiImage: result).resizable().scaledToFit().padding(14)
                } else if working {
                    ProgressView()
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "photo.badge.plus").font(.largeTitle).foregroundStyle(Theme.tertiary)
                        Text("選一張圖片").font(.footnote).foregroundStyle(Theme.secondary)
                    }
                }
            }
            .frame(width: 200, height: 200)

            HStack(spacing: 10) {
                PhotosPicker(selection: $item, matching: .images) { pickLabel("相簿", "photo.on.rectangle") }
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { showCamera = true } label: { pickLabel("相機", "camera") }
                }
                Button { showFiles = true } label: { pickLabel("檔案", "folder") }
            }

            Toggle("自動去背（只留下主體）", isOn: $cutout)
                .padding(.horizontal, 24)
                .onChange(of: cutout) { _, _ in process() }
            if cutoutFailed && cutout {
                Text("這張圖找不到主體，已改成裁成圓角方形。").font(.caption).foregroundStyle(Theme.secondary)
            }

            Button {
                if let result, let png = result.pngData(), let ref = IconStore.save(png: png) { pick(ref) }
            } label: {
                Text("使用這個圖示").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 13)
                    .background(Theme.accent, in: Capsule()).foregroundStyle(.white)
            }
            .disabled(result == nil)
            .opacity(result == nil ? 0.4 : 1)
            .padding(.horizontal, 24)

            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .onChange(of: item) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    original = img
                    process()
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { img in
                original = img
                process()
            }
            .ignoresSafeArea()
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image]) { res in
            if case .success(let url) = res {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
                    original = img
                    process()
                }
            }
        }
    }

    private func pickLabel(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Theme.card2, in: Capsule())
    }

    private func process() {
        guard let base = original else { return }
        working = true
        cutoutFailed = false
        Task {
            var out: UIImage?
            if cutout {
                out = await Cutout.apply(base)
                if out == nil { cutoutFailed = true }
            }
            if let o = out {
                result = IconRaster.fit(o, rounded: false)
            } else {
                result = IconRaster.fit(IconRaster.upright(base), rounded: true)
            }
            working = false
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let vc = UIImagePickerController()
        vc.sourceType = .camera
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onImage(img) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

// MARK: - 自己畫（點格畫布，可自動美化成立體貼紙）

struct IconStroke: Identifiable {
    let id = UUID()
    var points: [CGPoint]     // 0～1
    var colorIndex: Int
    var width: CGFloat        // 佔畫布寬度的比例
    var erase = false

    static let palette: [Color] = [
        .white,
        Color(red: 1.0, green: 0.27, blue: 0.23),
        Color(red: 1.0, green: 0.62, blue: 0.04),
        Color(red: 1.0, green: 0.84, blue: 0.04),
        Color(red: 0.19, green: 0.82, blue: 0.35),
        Color(red: 0.04, green: 0.52, blue: 1.0),
        Color(red: 0.75, green: 0.35, blue: 0.95),
    ]
}

struct IconStrokeCanvas: View {
    let strokes: [IconStroke]
    var live: IconStroke?
    var beautify: Bool

    var body: some View {
        Canvas { ctx, size in
            let all = strokes + (live.map { [$0] } ?? [])

            func path(_ s: IconStroke, offset: CGFloat = 0) -> Path {
                var p = Path()
                for (i, pt) in s.points.enumerated() {
                    let c = CGPoint(x: pt.x * size.width + offset, y: pt.y * size.height + offset)
                    if i == 0 { p.move(to: c) } else { p.addLine(to: c) }
                }
                if s.points.count == 1, let f = s.points.first {
                    p.addLine(to: CGPoint(x: f.x * size.width + offset + 0.1, y: f.y * size.height + offset))
                }
                return p
            }

            ctx.drawLayer { l in
                if beautify {
                    for s in all where !s.erase {
                        l.stroke(path(s), with: .color(.white),
                                 style: StrokeStyle(lineWidth: s.width * size.width + size.width * 0.05, lineCap: .round, lineJoin: .round))
                    }
                }
                for s in all {
                    l.blendMode = s.erase ? .clear : .normal
                    let color = IconStroke.palette[min(s.colorIndex, IconStroke.palette.count - 1)]
                    l.stroke(path(s), with: .color(s.erase ? .black : color),
                             style: StrokeStyle(lineWidth: s.width * size.width * (s.erase ? 1.6 : 1), lineCap: .round, lineJoin: .round))
                }
                l.blendMode = .normal
                if beautify {
                    // 光澤：每筆再畫一條偏左上的淡白細線
                    for s in all where !s.erase {
                        l.stroke(path(s, offset: -s.width * size.width * 0.18), with: .color(.white.opacity(0.35)),
                                 style: StrokeStyle(lineWidth: max(s.width * size.width * 0.3, 1), lineCap: .round, lineJoin: .round))
                    }
                }
            }
        }
        .shadow(color: beautify ? .black.opacity(0.4) : .clear, radius: 5, x: 0, y: 4)
    }
}

struct DrawIconView: View {
    var pick: (String) -> Void

    @State private var strokes: [IconStroke] = []
    @State private var live: IconStroke?
    @State private var colorIndex = 1
    @State private var width: CGFloat = 0.06
    @State private var erasing = false
    @State private var beautify = true

    private let side: CGFloat = 300

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Theme.card)
                Canvas { ctx, size in
                    let n = 16
                    for i in 1..<n {
                        for j in 1..<n {
                            let p = CGPoint(x: size.width * CGFloat(i) / CGFloat(n), y: size.height * CGFloat(j) / CGFloat(n))
                            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 1, y: p.y - 1, width: 2, height: 2)), with: .color(.white.opacity(0.12)))
                        }
                    }
                }
                IconStrokeCanvas(strokes: strokes, live: live, beautify: beautify)
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let p = CGPoint(x: min(max(v.location.x / side, 0), 1), y: min(max(v.location.y / side, 0), 1))
                        if live == nil {
                            live = IconStroke(points: [p], colorIndex: colorIndex, width: width, erase: erasing)
                        } else {
                            live?.points.append(p)
                        }
                    }
                    .onEnded { _ in
                        if let s = live { strokes.append(s) }
                        live = nil
                    }
            )

            HStack(spacing: 10) {
                ForEach(0..<IconStroke.palette.count, id: \.self) { i in
                    Circle().fill(IconStroke.palette[i]).frame(width: 28, height: 28)
                        .overlay(Circle().stroke(Color.white, lineWidth: (!erasing && colorIndex == i) ? 3 : 0).padding(-3))
                        .onTapGesture { colorIndex = i; erasing = false }
                }
            }

            HStack(spacing: 16) {
                ForEach([0.035, 0.06, 0.1], id: \.self) { w in
                    Circle().fill(Color.white).frame(width: 8 + w * 140, height: 8 + w * 140)
                        .opacity(width == w ? 1 : 0.35)
                        .onTapGesture { width = w }
                }
                Divider().frame(height: 24)
                Button { erasing.toggle() } label: {
                    Image(systemName: "eraser").foregroundStyle(erasing ? Color.orange : .white)
                }
                Button { if !strokes.isEmpty { strokes.removeLast() } } label: { Image(systemName: "arrow.uturn.backward") }
                Button { strokes.removeAll() } label: { Image(systemName: "trash") }
            }
            .font(.title3)
            .foregroundStyle(.white)

            Toggle("自動美化成立體貼紙", isOn: $beautify).padding(.horizontal, 24)

            Button(action: save) {
                Text("使用這個圖示").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 13)
                    .background(Theme.accent, in: Capsule()).foregroundStyle(.white)
            }
            .disabled(strokes.isEmpty)
            .opacity(strokes.isEmpty ? 0.4 : 1)
            .padding(.horizontal, 24)
        }
        .padding(.top, 4)
    }

    @MainActor
    private func save() {
        let view = IconStrokeCanvas(strokes: strokes, live: nil, beautify: beautify)
            .padding(16)
            .frame(width: 256, height: 256)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        if let png = renderer.uiImage?.pngData(), let ref = IconStore.save(png: png) { pick(ref) }
    }
}
