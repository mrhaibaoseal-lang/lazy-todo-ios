import SwiftUI
import SwiftData

/// 一個區塊的畫面。文字輸入由外面（BlockEditorSurface）處理，這裡只負責長相。
struct BlockRow: View {
    @Binding var block: Block
    let text: Binding<String>
    var focus: FocusState<UUID?>.Binding
    var allowSubpage: Bool
    var onDelete: () -> Void
    var onMove: (Int) -> Void
    var onChangeType: (BlockType) -> Void
    var onRecognize: () -> Void = {}
    @State private var showIconPicker = false
    @State private var editPrice = false
    @State private var editGear = false
    @Environment(\.shoppingList) private var shopping
    @Environment(\.modelContext) private var context
    // 不在每一行各掛一個 @Query（每打一字就全部重查，會卡）；要用時才查
    private func project(_ id: UUID) -> Project? {
        (try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })))?.first
    }
    @State private var openProject: Project?
    @Environment(\.openURL) private var openLink
    @Environment(\.noteAudioFile) private var noteAudio

    /// 有文字輸入框的區塊不掛長按選單：長按要留給系統的選字、貼上（格式、移動、刪除改由右邊的把手選單做）。
    /// 只有圖片、機位圖、分隔線、引用這種「沒有打字的地方」的區塊才掛長按選單。
    private static let menuTypes: Set<BlockType> = [.image, .icon, .cameraPlan, .divider, .noteRef]

    @ViewBuilder
    var body: some View {
        let base = content
            .frame(maxWidth: .infinity, alignment: .leading)
            .sheet(isPresented: $showIconPicker) { IconPickerSheet { block.icon = $0 } }
            .sheet(isPresented: $editPrice) { PriceEditSheet(block: $block) }
            .sheet(isPresented: $editGear) { GearEditSheet(block: $block) }
            .sheet(item: $openProject) { p in NavigationStack { ProjectDetailView(project: p) }.preferredColorScheme(.dark) }
        if Self.menuTypes.contains(block.type) {
            base.contextMenu { menuItems }
        } else {
            base
        }
    }

    @ViewBuilder
    private var menuItems: some View {
                if block.type == .icon {
                    Button { showIconPicker = true } label: { Label("更換圖示", systemImage: "face.smiling") }
                    Button { block.iconSize = 0 } label: { Label("小", systemImage: "textformat.size.smaller") }
                    Button { block.iconSize = 1 } label: { Label("中", systemImage: "textformat.size") }
                    Button { block.iconSize = 2 } label: { Label("大", systemImage: "textformat.size.larger") }
                }
                if block.type == .image {
                    Button(action: onRecognize) { Label("辨識圖片裡的文字", systemImage: "text.viewfinder") }
                }
                Button { onMove(-1) } label: { Label("上移", systemImage: "arrow.up") }
                Button { onMove(1) } label: { Label("下移", systemImage: "arrow.down") }
                Button(role: .destructive, action: onDelete) { Label("刪除區塊", systemImage: "trash") }
    }

    private func field(_ prompt: String, font: Font = .body, color: Color = .white) -> some View {
        let tint = block.colorKey.map { DrawerColor.color(for: $0) } ?? color
        let f = (block.bold ?? false) ? font.bold() : font
        // 文字前面藏了一個看不見的字元（偵測行首刪除鍵用），所以提示字自己畫
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            ZStack(alignment: .topLeading) {
                if block.text.isEmpty {
                    Text(prompt).font(font).foregroundStyle(Theme.tertiary).allowsHitTesting(false)
                }
                TextField("", text: text, axis: .vertical)
                    .font(f)
                    .foregroundStyle(tint)
                    .focused(focus, equals: block.id)
                    .accessibilityIdentifier("block.field")
            }
            .padding(.horizontal, (block.highlight ?? false) ? 4 : 0)
            .background((block.highlight ?? false) ? Color.yellow.opacity(0.28) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4))
            // 課堂筆記：有 [12:34] 時間標籤的行，旁邊出現 ▶ 跳到錄音那一秒
            if let file = noteAudio, let t = TimeTag.first(in: block.text) {
                Button { ClassAudioPlayer.shared.play(file: file, at: t) } label: {
                    Label(TimeTag.format(t), systemImage: "play.fill")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.orange.opacity(0.15), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeTag.play")
            }
            // 文字裡有網址：旁邊出現一個可以點開的連結按鈕
            if let u = LinkTools.firstURL(in: block.text) {
                Button { openLink(u) } label: {
                    Image(systemName: "arrow.up.right.square").foregroundStyle(Color.blue)
                }
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch block.type {
        case .h1:
            field("大標題", font: .system(size: 28, weight: .bold))
                .padding(.top, 8)
        case .h2:
            field("小標題", font: .system(size: 21, weight: .semibold))
                .padding(.top, 4)
        case .text:
            field("輸入文字，或打「/」插入", font: .body)
        case .todo:
            HStack(alignment: .top, spacing: 10) {
                Button { block.checked.toggle() } label: {
                    Image(systemName: block.checked ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(block.checked ? Theme.accent : Theme.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("block.check")
                field(shopping ? "要買什麼（可打價錢：SD卡 450 x2）" : "待辦", color: block.checked ? Theme.tertiary : .white)
                    .strikethrough(block.checked)
                if shopping || block.price != nil {
                    PriceTag(block: block) { editPrice = true }
                        .padding(.top, 2)
                }
                if let pid = block.projectID {
                    Button { openProject = project(pid) } label: {
                        Image(systemName: "folder.fill").foregroundStyle(Color.purple)
                    }
                    .buttonStyle(.plain)
                }
            }
        case .aiSummary:
            AISummaryBlockView(block: $block)
        case .audio:
            AudioBlockView(block: $block, onDelete: onDelete)
        case .gear:
            HStack(alignment: .center, spacing: 8) {
                GearStatusButton(block: $block)
                IconView(ref: GearGroup.icon((block.gear ?? GearInfo()).resolvedGroup(block.text)), size: 18)
                field("器材名稱", color: (block.gear?.status ?? "need") == "need" ? .white : Theme.secondary)
                GearTagMenu(block: $block) { editGear = true }
            }
        case .bullet:
            HStack(alignment: .top, spacing: 10) {
                Text("•").font(.title3).foregroundStyle(Theme.secondary)
                field("項目")
            }
        case .toggle:
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 8) {
                    Button { block.collapsed.toggle() } label: {
                        Image(systemName: "chevron.right")
                            .rotationEffect(.degrees(block.collapsed ? 0 : 90))
                            .foregroundStyle(Theme.secondary)
                            .frame(width: 20, height: 24)
                    }
                    .buttonStyle(.plain)
                    field("收合段落標題", font: .headline)
                }
                if !block.collapsed {
                    TextField("內容", text: $block.body, axis: .vertical)
                        .foregroundStyle(Theme.secondary)
                        .padding(.leading, 28)
                }
            }
        case .callout:
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lightbulb.fill").foregroundStyle(.yellow)
                field("提示")
            }
            .padding(12)
            .background(Color.yellow.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        case .table:
            TableBlockView(rows: $block.rows)
        case .link:
            LinkBlockView(block: $block)
        case .subpage:
            HStack(spacing: 10) {
                Button { showIconPicker = true } label: {
                    IconView(ref: block.icon ?? IconRef.emoji("memo"), size: 30)
                }
                .buttonStyle(.plain)
                field("子頁面標題", font: .headline)
                NavigationLink {
                    SubpageEditor(block: $block)
                } label: {
                    Image(systemName: "chevron.right").foregroundStyle(Theme.secondary)
                        .frame(width: 32, height: 32)
                }
            }
            .padding(12)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        case .noteRef:
            RefBlockView(block: block)
        case .image:
            if let n = block.photo {
                PhotoView(name: n, thumb: false)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Label("圖片檔不見了", systemImage: "photo").foregroundStyle(Theme.secondary)
            }
        case .icon:
            let side: CGFloat = [56, 96, 168][min(max(block.iconSize ?? 1, 0), 2)]
            Button { showIconPicker = true } label: {
                IconView(ref: block.icon, size: side)
                    .padding(14)
                    .glass(RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("block.icon")
        case .cameraPlan:
            CameraPlanBlockView(block: $block)
        case .storyboard:
            StoryboardBlockView(block: $block)
        case .divider:
            Divider().overlay(Color.white.opacity(0.2)).padding(.vertical, 8)
        case .scene:
            field("場景（例如 內・咖啡廳・日）", font: .system(size: 17, weight: .heavy))
                .padding(.vertical, 6)
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    Rectangle().fill(Theme.accent).frame(width: 3)
                }
        case .action:
            field("動作描述")
        case .character:
            field("角色", font: .system(size: 16, weight: .semibold))
                .multilineTextAlignment(.center)
                .padding(.top, 8)
        case .dialogue:
            field("對白")
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
        case .transition:
            field("轉場", color: Theme.secondary)
                .multilineTextAlignment(.trailing)
        }
    }
}

// MARK: - 表格

struct TableBlockView: View {
    @Binding var rows: [[String]]

    private func cell(_ r: Int, _ c: Int) -> Binding<String> {
        Binding(
            get: { (r < rows.count && c < rows[r].count) ? rows[r][c] : "" },
            set: { if r < rows.count && c < rows[r].count { rows[r][c] = $0 } }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 1) {
                ForEach(0..<rows.count, id: \.self) { r in
                    HStack(spacing: 1) {
                        ForEach(0..<(rows[r].count), id: \.self) { c in
                            TextField(r == 0 ? "標題" : "", text: cell(r, c), axis: .vertical)
                                .font(r == 0 ? .subheadline.weight(.semibold) : .subheadline)
                                .padding(8)
                                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                                .background(r == 0 ? Theme.card2 : Theme.card)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 14) {
                Button {
                    let n = rows.first?.count ?? 2
                    rows.append(Array(repeating: "", count: n))
                } label: { Label("加一列", systemImage: "plus") }
                Button {
                    for i in rows.indices { rows[i].append("") }
                } label: { Label("加一欄", systemImage: "plus") }
                if rows.count > 1 {
                    Button { rows.removeLast() } label: { Label("減一列", systemImage: "minus") }
                }
                if (rows.first?.count ?? 0) > 1 {
                    Button {
                        for i in rows.indices { rows[i].removeLast() }
                    } label: { Label("減一欄", systemImage: "minus") }
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.secondary)
        }
    }
}

// MARK: - 網址預覽

struct LinkBlockView: View {
    @Binding var block: Block
    @Environment(\.openURL) private var openURL

    private var urlBinding: Binding<String> {
        Binding(get: { block.url ?? "" }, set: { block.url = $0 })
    }

    var body: some View {
        if let s = block.url, let u = URL(string: s), !s.isEmpty {
            Button { openURL(u) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "link")
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LinkTools.sourceName(u)).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Text(s).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(Theme.tertiary)
                }
                .padding(12)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        } else {
            HStack {
                Image(systemName: "link").foregroundStyle(Theme.secondary)
                TextField("貼上網址", text: urlBinding)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
            }
            .padding(12)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}

// MARK: - 引用其他筆記

struct RefBlockView: View {
    let block: Block
    @Query private var notes: [Note]
    @State private var opened: Note?

    private var target: Note? { notes.first { $0.id == block.refID } }

    var body: some View {
        Group {
            if let n = target {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.turn.down.right").foregroundStyle(n.drawer.tint)
                        Text(n.headline.isEmpty ? "（無標題）" : n.headline)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        Spacer()
                        Text(block.refMode == "sync" ? "同步" : "連結")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(n.drawer.tint)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(n.drawer.tint.opacity(0.18), in: Capsule())
                    }
                    if block.refMode == "sync" {
                        ReadOnlyBlocks(blocks: n.blocksOrLegacy)
                    }
                }
                .padding(12)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(n.drawer.tint).frame(width: 3).padding(.vertical, 8)
                }
                .onTapGesture { opened = n }
            } else {
                Label("找不到被引用的筆記（可能已刪除）", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }
        }
        .sheet(item: $opened) { NoteDetailSheet(note: $0) }
    }
}

/// 唯讀顯示一串區塊（同步引用用）。
struct ReadOnlyBlocks: View {
    let blocks: [Block]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(blocks) { b in line(b) }
        }
    }

    @ViewBuilder
    private func line(_ b: Block) -> some View {
        switch b.type {
        case .h1:
            Text(b.text).font(.title3.weight(.bold)).foregroundStyle(.white)
        case .h2, .scene:
            Text(b.text).font(.headline).foregroundStyle(.white)
        case .todo:
            Label(b.text, systemImage: b.checked ? "checkmark.circle.fill" : "circle")
                .font(.subheadline).foregroundStyle(b.checked ? Theme.tertiary : .white)
        case .bullet:
            Text("• " + b.text).font(.subheadline).foregroundStyle(.white)
        case .divider:
            Divider()
        case .image:
            if let n = b.photo { PhotoView(name: n).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)) }
        case .icon:
            IconView(ref: b.icon, size: 32)
        case .cameraPlan:
            if let plan = b.plan {
                CameraPlanCanvas(plan: .constant(plan))
            }
        case .storyboard:
            ForEach(Array((b.frames ?? []).enumerated()), id: \.offset) { i, f in
                Text("分鏡 \(i + 1)" + (f.shot.isEmpty ? "" : "（\(f.shot)）") + (f.caption.isEmpty ? "" : "：\(f.caption)"))
                    .font(.caption).foregroundStyle(Theme.secondary)
            }
        case .table:
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(b.rows.enumerated()), id: \.offset) { _, row in
                    Text(row.joined(separator: "  |  ")).font(.caption).foregroundStyle(Theme.secondary)
                }
            }
        case .noteRef:
            Text("↳ 引用：" + b.text).font(.caption).foregroundStyle(Theme.secondary)
        case .subpage:
            Label(b.text, systemImage: "doc.text").font(.subheadline).foregroundStyle(.white)
        case .link:
            Label(b.url ?? "", systemImage: "link").font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
        case .toggle:
            Text(b.text).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
        default:
            Text(b.text).font(.subheadline).foregroundStyle(.white.opacity(0.9))
        }
    }
}
