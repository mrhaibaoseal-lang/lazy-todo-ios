import SwiftUI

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

    @State private var live: [[Double]] = []

    init(plan: Binding<CameraPlan>, editable: Bool = false, mode: PlanMode = .move,
         selected: Binding<UUID?> = .constant(nil), penKey: String = "white") {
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
                ForEach($plan.items) { $item in
                    PlanItemView(item: item, isSelected: selected == item.id)
                        .position(x: item.x * w, y: item.y * h)
                        .gesture(
                            DragGesture(minimumDistance: 0, coordinateSpace: .named("plan"))
                                .onChanged { v in
                                    guard editable, mode == .move else { return }
                                    selected = item.id
                                    item.x = min(max(v.location.x / w, 0.02), 0.98)
                                    item.y = min(max(v.location.y / h, 0.02), 0.98)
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
        .aspectRatio(4.0 / 3.0, contentMode: .fit)
    }
}

struct PlanItemView: View {
    let item: PlanItem
    var isSelected: Bool

    var body: some View {
        let info = PlanKind.info(item.kind)
        VStack(spacing: 2) {
            if item.kind == "text" {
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
    @Environment(\.dismiss) private var dismiss

    @State private var mode: PlanMode = .move
    @State private var selected: UUID?
    @State private var penKey = "white"

    private var selectedIndex: Int? { plan.items.firstIndex { $0.id == selected } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                CameraPlanCanvas(plan: $plan, editable: true, mode: mode, selected: $selected, penKey: penKey)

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
                ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var palette: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("點一下加進畫面，再用手指拖到位置").font(.caption).foregroundStyle(Theme.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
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
            Button { editing = true } label: {
                Label((block.plan?.items.isEmpty ?? true) && (block.plan?.strokes.isEmpty ?? true) ? "開始畫機位圖" : "編輯機位圖",
                      systemImage: "camera.viewfinder")
                    .font(.footnote.weight(.semibold))
            }
        }
        .fullScreenCover(isPresented: $editing) { CameraPlanEditor(plan: planBinding) }
    }
}
