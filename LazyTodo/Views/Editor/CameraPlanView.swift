import SwiftUI
import UIKit
import CoreTransferable
import UniformTypeIdentifiers

enum PlanKind {
    static let all: [(kind: String, name: String, icon: String, color: Color)] = [
        ("camera", "攝影機", "video.fill", Color(red: 0.04, green: 0.52, blue: 1.0)),
        ("actor", "演員", "person.fill", Color(red: 1.0, green: 0.62, blue: 0.04)),
        ("light", "燈", "lightbulb.fill", Color(red: 1.0, green: 0.84, blue: 0.04)),
        ("prop", "道具", "shippingbox.fill", Color(red: 0.19, green: 0.82, blue: 0.35)),
        ("arrow", "運動箭頭", "arrow.right", Color.white),
        ("text", "文字", "textformat", Color(red: 0.75, green: 0.35, blue: 0.95)),
    ]

    static func info(_ kind: String) -> (name: String, icon: String, color: Color) {
        let f = all.first { $0.kind == kind } ?? all[0]
        return (f.name, f.icon, f.color)
    }
}

enum PlanMode: String, CaseIterable, Identifiable {
    case move = "移動", draw = "手繪"
    var id: String { rawValue }
}

/// 機位圖畫板：有格線的畫面，圖示用拖的，也能手繪。座標都是 0～1 的比例。
struct CameraPlanCanvas: View {
    @Binding var plan: CameraPlan
    var editable = false
    var mode: PlanMode = .move
    @Binding var selected: UUID?
    var penKey: String = "white"
    var aspect: Double = 4.0 / 3.0

    @State private var live: [[Double]] = []

    init(plan: Binding<CameraPlan>, editable: Bool = false, mode: PlanMode = .move,
         selected: Binding<UUID?> = .constant(nil), penKey: String = "white", aspect: Double = 4.0 / 3.0) {
        self.aspect = aspect
        self._plan = plan
        self.editable = editable
        self.mode = mode
        self._selected = selected
        self.penKey = penKey
    }

    static func penColor(_ key: String) -> Color {
        switch key {
        case "red": return Color(red: 1.0, green: 0.27, blue: 0.23)
        case "yellow": return Color(red: 1.0, green: 0.84, blue: 0.04)
        case "blue": return Color(red: 0.04, green: 0.52, blue: 1.0)
        case "green": return Color(red: 0.19, green: 0.82, blue: 0.35)
        default: return .white
        }
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                Color(red: 0.1, green: 0.1, blue: 0.11)

                // 格線
                Canvas { ctx, size in
                    var p = Path()
                    let cols = 8, rows = 6
                    for i in 1..<cols {
                        let x = size.width * CGFloat(i) / CGFloat(cols)
                        p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height))
                    }
                    for j in 1..<rows {
                        let y = size.height * CGFloat(j) / CGFloat(rows)
                        p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    ctx.stroke(p, with: .color(.white.opacity(0.07)), lineWidth: 0.5)
                }

                // 手繪
                Canvas { ctx, size in
                    func draw(_ pts: [[Double]], _ color: Color) {
                        guard pts.count > 1 else { return }
                        var path = Path()
                        for (i, pt) in pts.enumerated() where pt.count == 2 {
                            let cg = CGPoint(x: pt[0] * size.width, y: pt[1] * size.height)
                            if i == 0 { path.move(to: cg) } else { path.addLine(to: cg) }
                        }
                        ctx.stroke(path, with: .color(color),
                                   style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    }
                    for s in plan.strokes { draw(s.points, Self.penColor(s.colorKey)) }
                    draw(live, Self.penColor(penKey))
                }

                // 圖示
                // 用 id 找（不用 ForEach($plan.items)），刪掉圖示時才不會索引超出範圍閃退
                ForEach(plan.items) { item in
                    PlanItemView(item: item, isSelected: selected == item.id)
                        .position(x: item.x * w, y: item.y * h)
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named("plan"))
                                .onChanged { v in
                                    guard editable, mode == .move,
                                          let i = plan.items.firstIndex(where: { $0.id == item.id }) else { return }
                                    selected = item.id
                                    plan.items[i].x = min(max(v.location.x / w, 0.02), 0.98)
                                    plan.items[i].y = min(max(v.location.y / h, 0.02), 0.98)
                                }
                        )
                        .allowsHitTesting(editable && mode == .move)
                }

                if editable && mode == .draw {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named("plan"))
                                .onChanged { v in
                                    live.append([min(max(v.location.x / w, 0), 1), min(max(v.location.y / h, 0), 1)])
                                }
                                .onEnded { _ in
                                    if live.count > 1 { plan.strokes.append(PlanStroke(points: live, colorKey: penKey)) }
                                    live = []
                                }
                        )
                }
            }
            .coordinateSpace(name: "plan")
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 0.5))
            .onTapGesture { if editable { selected = nil } }
        }
        .aspectRatio(aspect, contentMode: .fit)
    }
}

struct PlanItemView: View {
    let item: PlanItem
    var isSelected: Bool

    var body: some View {
        let info = PlanKind.info(item.kind)
        VStack(spacing: 2) {
            if item.kind == "custom" {
                IconView(ref: item.icon, size: 40)
                    .rotationEffect(.degrees(item.rotation))
                if !item.label.isEmpty {
                    Text(item.label).font(.caption2.weight(.semibold)).foregroundStyle(.white)
                }
            } else if item.kind == "text" {
                Text(item.label.isEmpty ? "文字" : item.label)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(info.color)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
            } else {
                Image(systemName: info.icon)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(item.kind == "arrow" ? Color.black : .white)
                    .frame(width: 34, height: 34)
                    .background(info.color, in: Circle())
                    .rotationEffect(.degrees(item.rotation))
                if !item.label.isEmpty {
                    Text(item.label).font(.caption2.weight(.semibold)).foregroundStyle(.white)
                }
            }
        }
        .padding(4)
        .overlay(
            RoundedRectangle(cornerRadius: 10).stroke(Color.white, lineWidth: isSelected ? 1.5 : 0)
        )
    }
}

/// 全螢幕機位圖編輯器。
struct CameraPlanEditor: View {
    @Binding var plan: CameraPlan
    var aspect: Double = 4.0 / 3.0
    @Environment(\.dismiss) private var dismiss

    @State private var mode: PlanMode = .move
    @State private var selected: UUID?
    @State private var penKey = "white"
    @State private var showIconPicker = false
    @State private var undoStack: [CameraPlan] = []
    @State private var redoStack: [CameraPlan] = []
    @State private var lastChange: Date = .distantPast
    @State private var restoring = false

    private var selectedIndex: Int? { plan.items.firstIndex { $0.id == selected } }

    private static let clipPrefix = "lazytodo-plan:"

    private func recordUndo(_ old: CameraPlan) {
        guard !restoring else { restoring = false; return }
        // 拖曳時連續的變動 0.8 秒內算同一步
        if Date().timeIntervalSince(lastChange) > 0.8 {
            undoStack.append(old)
            if undoStack.count > 50 { undoStack.removeFirst() }
            redoStack.removeAll()
        }
        lastChange = Date()
    }

    private func undo() {
        guard let p = undoStack.popLast() else { return }
        redoStack.append(plan); restoring = true; plan = p; lastChange = .distantPast
    }

    private func redo() {
        guard let p = redoStack.popLast() else { return }
        undoStack.append(plan); restoring = true; plan = p; lastChange = .distantPast
    }

    /// 複製整張機位圖到剪貼簿（可以貼到別則筆記的機位圖、分鏡格）。
    private func copyPlan() {
        guard let d = try? JSONEncoder().encode(plan) else { return }
        UIPasteboard.general.string = Self.clipPrefix + d.base64EncodedString()
    }

    private var clipboardPlan: CameraPlan? {
        guard let s = UIPasteboard.general.string, s.hasPrefix(Self.clipPrefix),
              let d = Data(base64Encoded: String(s.dropFirst(Self.clipPrefix.count))) else { return nil }
        return try? JSONDecoder().decode(CameraPlan.self, from: d)
    }

    /// 貼上：把剪貼簿裡的圖示與線條加進目前這張（全部換新 id）。
    private func pastePlan() {
        guard let p = clipboardPlan else { return }
        plan.items += p.items.map { var x = $0; x.id = UUID(); return x }
        plan.strokes += p.strokes
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                CameraPlanCanvas(plan: $plan, editable: true, mode: mode, selected: $selected, penKey: penKey, aspect: aspect)

                Picker("模式", selection: $mode) {
                    ForEach(PlanMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                if mode == .move {
                    palette
                    if let i = selectedIndex { selectedControls(i) }
                } else {
                    penControls
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("機位圖")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: PlanImage(plan: plan, aspect: aspect), preview: SharePreview("機位圖")) {
                        Label("匯出圖片", systemImage: "square.and.arrow.up")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(undoStack.isEmpty)
                    Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(redoStack.isEmpty)
                    Menu {
                        Button { copyPlan() } label: { Label("複製整張", systemImage: "doc.on.doc") }
                        Button { pastePlan() } label: { Label("貼上", systemImage: "doc.on.clipboard") }
                        Button(role: .destructive) { plan = CameraPlan(); selected = nil } label: { Label("清空", systemImage: "trash") }
                    } label: { Image(systemName: "ellipsis.circle") }
                    Button("完成") { dismiss() }
                }
            }
            .onChange(of: plan) { old, _ in recordUndo(old) }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showIconPicker) {
            IconPickerSheet { ref in
                var item = PlanItem(kind: "custom", x: 0.5, y: 0.5)
                item.icon = ref
                plan.items.append(item)
                selected = item.id
            }
        }
    }

    private var palette: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("點一下加進畫面，再用手指拖到位置").font(.caption).foregroundStyle(Theme.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button { showIconPicker = true } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                                .background(Theme.card2, in: Circle())
                            Text("自訂道具").font(.caption2).foregroundStyle(.white)
                        }
                    }
                    ForEach(PlanKind.all, id: \.kind) { k in
                        Button { add(k.kind) } label: {
                            VStack(spacing: 4) {
                                Image(systemName: k.icon)
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundStyle(k.kind == "arrow" ? Color.black : .white)
                                    .frame(width: 48, height: 48)
                                    .background(k.color, in: Circle())
                                Text(k.name).font(.caption2).foregroundStyle(.white)
                            }
                        }
                    }
                }
            }
        }
    }

    private func add(_ kind: String) {
        let offset = Double(plan.items.count % 5) * 0.04
        let item = PlanItem(kind: kind, x: 0.5 + offset, y: 0.5 + offset)
        plan.items.append(item)
        selected = item.id
    }

    private func selectedControls(_ i: Int) -> some View {
        HStack(spacing: 10) {
            Button { plan.items[i].rotation -= 15 } label: { Image(systemName: "rotate.left") }
            Button { plan.items[i].rotation += 15 } label: { Image(systemName: "rotate.right") }
            TextField("標籤（例如 A 機）", text: Binding(
                get: { i < plan.items.count ? plan.items[i].label : "" },
                set: { if i < plan.items.count { plan.items[i].label = $0 } }
            ))
            .padding(8)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Button {
                var copy = plan.items[i]
                copy.id = UUID()
                copy.x = min(copy.x + 0.06, 0.95)
                copy.y = min(copy.y + 0.06, 0.95)
                plan.items.append(copy)
                selected = copy.id
            } label: { Image(systemName: "plus.square.on.square") }
            Button(role: .destructive) {
                plan.items.remove(at: i)
                selected = nil
            } label: { Image(systemName: "trash") }
        }
        .font(.title3)
        .foregroundStyle(.white)
    }

    private var penControls: some View {
        HStack(spacing: 14) {
            ForEach(["white", "red", "yellow", "blue", "green"], id: \.self) { k in
                Circle()
                    .fill(CameraPlanCanvas.penColor(k))
                    .frame(width: 30, height: 30)
                    .overlay(Circle().stroke(Color.white, lineWidth: penKey == k ? 3 : 0).padding(-4))
                    .onTapGesture { penKey = k }
            }
            Spacer()
            Button { if !plan.strokes.isEmpty { plan.strokes.removeLast() } } label: { Image(systemName: "arrow.uturn.backward") }
            Button { plan.strokes.removeAll() } label: { Image(systemName: "trash") }
        }
        .font(.title3)
        .foregroundStyle(.white)
    }
}

/// 編輯器裡的機位圖區塊（點一下開全螢幕編輯）。
struct CameraPlanBlockView: View {
    @Binding var block: Block
    @State private var editing = false

    private var planBinding: Binding<CameraPlan> {
        Binding(get: { block.plan ?? CameraPlan() }, set: { block.plan = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CameraPlanCanvas(plan: planBinding)
                .onTapGesture { editing = true }
            ShareLink(item: PlanImage(plan: block.plan ?? CameraPlan(), aspect: 4.0 / 3.0), preview: SharePreview("機位圖")) {
                Label("匯出圖片", systemImage: "square.and.arrow.up").font(.footnote)
            }
            Button { editing = true } label: {
                Label((block.plan?.items.isEmpty ?? true) && (block.plan?.strokes.isEmpty ?? true) ? "開始畫機位圖" : "編輯機位圖",
                      systemImage: "camera.viewfinder")
                    .font(.footnote.weight(.semibold))
            }
        }
        .fullScreenCover(isPresented: $editing) { CameraPlanEditor(plan: planBinding) }
    }
}

/// 機位圖／分鏡草圖匯出成 PNG（按分享時才畫）。
struct PlanImage: Transferable {
    let plan: CameraPlan
    let aspect: Double

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { item in
            let data: Data? = await MainActor.run { PlanImage.render(item.plan, aspect: item.aspect) }
            guard let data else { throw CocoaError(.fileWriteUnknown) }
            return data
        }
    }

    @MainActor
    static func render(_ plan: CameraPlan, aspect: Double) -> Data? {
        let width: CGFloat = 1200
        let view = CameraPlanCanvas(plan: .constant(plan), aspect: aspect)
            .frame(width: width, height: width / aspect)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        return renderer.uiImage?.pngData()
    }
}

/// 分鏡格區塊：一排排小格子，每格一張草圖＋說明＋鏡頭大小。
struct StoryboardBlockView: View {
    @Binding var block: Block
    @State private var editingID: UUID?

    private var frames: Binding<[StoryFrame]> {
        Binding(get: { block.frames ?? [] }, set: { block.frames = $0 })
    }

    private func planBinding(_ id: UUID) -> Binding<CameraPlan> {
        Binding(
            get: { frames.wrappedValue.first { $0.id == id }?.plan ?? CameraPlan() },
            set: { new in
                var arr = frames.wrappedValue
                if let i = arr.firstIndex(where: { $0.id == id }) {
                    arr[i].plan = new
                    frames.wrappedValue = arr
                }
            }
        )
    }

    private func update(_ id: UUID, _ change: (inout StoryFrame) -> Void) {
        var arr = frames.wrappedValue
        guard let i = arr.firstIndex(where: { $0.id == id }) else { return }
        change(&arr[i])
        frames.wrappedValue = arr
    }

    private func captionBinding(_ id: UUID) -> Binding<String> {
        Binding(get: { frames.wrappedValue.first { $0.id == id }?.caption ?? "" },
                set: { v in update(id) { $0.caption = v } })
    }

    private func moveFrame(_ id: UUID, by d: Int) {
        var arr = frames.wrappedValue
        guard let i = arr.firstIndex(where: { $0.id == id }), arr.indices.contains(i + d) else { return }
        arr.swapAt(i, i + d)
        frames.wrappedValue = arr
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 12) {
                // 用 id 找（不用 ForEach($frames)），刪掉一格時才不會閃退
                ForEach(Array(frames.wrappedValue.enumerated()), id: \.element.id) { idx, frame in
                    let id = frame.id
                    VStack(alignment: .leading, spacing: 6) {
                        CameraPlanCanvas(plan: .constant(frame.plan), aspect: 16.0 / 9.0)
                            .overlay(alignment: .topLeading) {
                                Text("\(idx + 1)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 20, height: 20)
                                    .background(Theme.accent, in: Circle())
                                    .padding(6)
                            }
                            .onTapGesture { editingID = id }
                            // 長按選單只掛在草圖上，說明文字的長按留給選字、貼上
                            .contextMenu {
                                Button { editingID = id } label: { Label("畫這格", systemImage: "pencil.tip") }
                                Button { moveFrame(id, by: -1) } label: { Label("往前", systemImage: "arrow.left") }
                                Button { moveFrame(id, by: 1) } label: { Label("往後", systemImage: "arrow.right") }
                                Button {
                                    var arr = frames.wrappedValue
                                    if let i = arr.firstIndex(where: { $0.id == id }) {
                                        var c = arr[i]; c.id = UUID(); arr.insert(c, at: i + 1)
                                        frames.wrappedValue = arr
                                    }
                                } label: { Label("複製這格", systemImage: "plus.square.on.square") }
                                Button(role: .destructive) {
                                    frames.wrappedValue.removeAll { $0.id == id }
                                } label: { Label("刪除這格", systemImage: "trash") }
                            }
                        TextField("這格在演什麼", text: captionBinding(id), axis: .vertical)
                            .font(.caption)
                            .foregroundStyle(.white)
                        Menu {
                            ForEach(ShotSize.all, id: \.self) { s in Button(s) { update(id) { $0.shot = s } } }
                            Button("不標") { update(id) { $0.shot = "" } }
                        } label: {
                            Text(frame.shot.isEmpty ? "鏡頭大小" : frame.shot)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(frame.shot.isEmpty ? Theme.tertiary : Theme.accent)
                        }
                    }
                }
            }
            Button { frames.wrappedValue.append(StoryFrame()) } label: {
                Label("加一格", systemImage: "plus.rectangle").font(.footnote.weight(.semibold))
            }
        }
        .fullScreenCover(isPresented: Binding(get: { editingID != nil }, set: { if !$0 { editingID = nil } })) {
            if let id = editingID {
                CameraPlanEditor(plan: planBinding(id), aspect: 16.0 / 9.0)
            }
        }
    }
}
