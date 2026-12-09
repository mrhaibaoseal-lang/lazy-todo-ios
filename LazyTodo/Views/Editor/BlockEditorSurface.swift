import SwiftUI
import SwiftData
import PhotosUI

/// 區塊編輯器的主體：捲動區（標題區＋區塊列＋底部）、鍵盤上方玻璃工具列、插入面板、引用筆記選擇。
struct BlockEditorSurface<Header: View, Footer: View>: View {
    @Binding var blocks: [Block]
    var isScript = false
    var allowSubpage = true
    var currentNoteID: UUID? = nil
    @ViewBuilder var header: () -> Header
    @ViewBuilder var footer: () -> Footer

    @FocusState private var focus: UUID?
    @State private var showInsert = false
    @State private var showRefPicker = false
    @State private var openRefAfterInsert = false
    @State private var pendingTarget: UUID?
    @State private var showPhotoPicker = false
    @State private var openPhotoAfterInsert = false
    @State private var photoItems: [PhotosPickerItem] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header()

                VStack(alignment: .leading, spacing: 10) {
                    // 用 id 查找綁定（不用 ForEach($blocks)），刪除／合併區塊時才不會索引超出範圍閃退
                    ForEach(blocks.map(\.id), id: \.self) { id in
                        HStack(alignment: .top, spacing: 6) {
                            BlockRow(
                                block: blockBinding(id),
                                text: textBinding(id),
                                focus: $focus,
                                allowSubpage: allowSubpage,
                                onDelete: { delete(id) },
                                onMove: { move(id, by: $0) },
                                onChangeType: { setType($0, for: id) },
                                onRecognize: { recognize(id) }
                            )
                            Image(systemName: "line.3.horizontal")
                                .font(.caption)
                                .foregroundStyle(Theme.tertiary)
                                .frame(width: 22, height: 28)
                                .contentShape(Rectangle())
                                .draggable(id.uuidString)
                        }
                        .dropDestination(for: String.self) { items, _ in
                            guard let s = items.first, let from = UUID(uuidString: s) else { return false }
                            moveBefore(from, target: id)
                            return true
                        }
                    }
                }

                // 點空白處在最後加一段
                Color.clear
                    .frame(height: 80)
                    .contentShape(Rectangle())
                    .onTapGesture { appendEmpty() }

                footer()
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.bg.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if focus != nil { toolbar }
        }
        .sheet(isPresented: $showInsert, onDismiss: {
            if openRefAfterInsert {
                openRefAfterInsert = false
                showRefPicker = true
            }
            if openPhotoAfterInsert {
                openPhotoAfterInsert = false
                showPhotoPicker = true
            }
        }) {
            InsertPanel(allowSubpage: allowSubpage, isScript: isScript) { type in
                if type == .noteRef { openRefAfterInsert = true } else if type == .image { openPhotoAfterInsert = true } else { insert(type) }
                showInsert = false
            }
            .presentationDetents([.medium])
            .presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $showRefPicker) {
            RefPickerSheet(excluding: currentNoteID) { note, mode in
                applyRef(note, mode: mode)
                showRefPicker = false
            }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItems, maxSelectionCount: 4, matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await addPhotos(items) }
        }
        .onAppear {
            if blocks.isEmpty { blocks = [Block(isScript ? .scene : .text)] }
        }
    }

    // MARK: - 玻璃工具列

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button {
                pendingTarget = focus
                showInsert = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Theme.accent, in: Circle())
            }

            if isScript {
                scriptBar
            } else {
                HStack(spacing: 2) {
                    Menu {
                        Button("大標題") { setType(.h1) }
                        Button("小標題") { setType(.h2) }
                        Button("文字") { setType(.text) }
                        Button("項目清單") { setType(.bullet) }
                        Button("收合段落") { setType(.toggle) }
                        Button("提示框") { setType(.callout) }
                    } label: { toolIcon("textformat") }
                    Button { setType(.todo) } label: { toolIcon("checkmark.circle") }
                    Button { pendingTarget = focus; insert(.table) } label: { toolIcon("tablecells") }
                    Button { pendingTarget = focus; showPhotoPicker = true } label: { toolIcon("photo") }
                    Button { pendingTarget = focus; showRefPicker = true } label: { toolIcon("at") }
                    Spacer(minLength: 0)
                    Button { focus = nil } label: { toolIcon("keyboard.chevron.compact.down") }
                }
                .padding(.horizontal, 6)
                .frame(height: 44)
                .glass(Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func toolIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 44, height: 40)
    }

    private var scriptBar: some View {
        let items: [(String, BlockType)] = [
            ("場景", .scene), ("動作", .action), ("角色", .character), ("對白", .dialogue), ("轉場", .transition)
        ]
        let current = focus.flatMap { id in blocks.first { $0.id == id }?.type }
        return HStack(spacing: 2) {
            ForEach(items, id: \.0) { item in
                Button { setType(item.1, forceSet: true) } label: {
                    Text(item.0)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(current == item.1 ? Theme.accent : Color.clear, in: Capsule())
                }
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 44)
        .glass(Capsule())
    }

    // MARK: - 輸入處理

    private func index(_ id: UUID) -> Int? { blocks.firstIndex { $0.id == id } }

    private func blockBinding(_ id: UUID) -> Binding<Block> {
        Binding(
            get: { blocks.first { $0.id == id } ?? Block() },
            set: { nb in if let i = index(id) { blocks[i] = nb } }
        )
    }

    private func textBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { blocks.first { $0.id == id }?.text ?? "" },
            set: { handleInput(id, $0) }
        )
    }

    private func nextType(after t: BlockType) -> BlockType {
        switch t {
        case .todo: return .todo
        case .bullet: return .bullet
        case .scene: return .action
        case .action: return .action
        case .character: return .dialogue
        case .dialogue: return .character
        case .transition: return .scene
        default: return .text
        }
    }

    private func handleInput(_ id: UUID, _ new: String) {
        guard let i = index(id) else { return }
        let type = blocks[i].type

        // Enter：換下一個區塊
        if let nl = new.firstIndex(of: "\n") {
            let head = String(new[..<nl])
            let tail = String(new[new.index(after: nl)...]).replacingOccurrences(of: "\n", with: " ")
            if (type == .todo || type == .bullet) && head.isEmpty && tail.isEmpty {
                blocks[i].type = .text   // 空的清單項目再按 Enter：跳出清單
                blocks[i].text = ""
                return
            }
            blocks[i].text = head
            let nb = Block(nextType(after: type), text: tail)
            blocks.insert(nb, at: i + 1)
            let nid = nb.id
            DispatchQueue.main.async { focus = nid }
            return
        }

        // 打字捷徑
        if type == .text {
            switch new {
            case "# ": blocks[i].type = .h1; blocks[i].text = ""; return
            case "## ": blocks[i].type = .h2; blocks[i].text = ""; return
            case "- ", "* ": blocks[i].type = .bullet; blocks[i].text = ""; return
            case "[] ", "[ ] ": blocks[i].type = .todo; blocks[i].text = ""; return
            case "> ": blocks[i].type = .toggle; blocks[i].text = ""; return
            case "---": blocks[i].type = .divider; blocks[i].text = ""; appendEmptyAfter(i); return
            case "/":
                blocks[i].text = ""
                pendingTarget = id
                showInsert = true
                return
            default: break
            }
            // 貼上網址：變成預覽卡
            let trimmed = new.trimmingCharacters(in: .whitespacesAndNewlines)
            if let u = LinkTools.firstURL(in: trimmed), u.absoluteString == trimmed {
                blocks[i].type = .link
                blocks[i].url = trimmed
                blocks[i].text = ""
                appendEmptyAfter(i)
                return
            }
        }

        // 「@」：引用其他筆記
        if !isScript, new == "@" || new.hasSuffix(" @") {
            blocks[i].text = String(new.dropLast())
            pendingTarget = id
            showRefPicker = true
            return
        }

        blocks[i].text = new
    }

    private func appendEmptyAfter(_ i: Int) {
        guard i + 1 >= blocks.count || blocks[i + 1].type != .text || !blocks[i + 1].text.isEmpty else { return }
        let nb = Block(.text)
        blocks.insert(nb, at: i + 1)
        let nid = nb.id
        DispatchQueue.main.async { focus = nid }
    }

    private func appendEmpty() {
        if let last = blocks.last, last.type == .text, last.text.isEmpty {
            focus = last.id
            return
        }
        let nb = Block(isScript ? .action : .text)
        blocks.append(nb)
        let nid = nb.id
        DispatchQueue.main.async { focus = nid }
    }

    // MARK: - 區塊操作

    private func setType(_ t: BlockType, for id: UUID? = nil, forceSet: Bool = false) {
        guard let target = id ?? focus, let i = index(target) else { return }
        if blocks[i].type == t && !forceSet { blocks[i].type = .text } else { blocks[i].type = t }
        if t == .table && blocks[i].rows.isEmpty { blocks[i].rows = [["", ""], ["", ""]] }
    }

    private func delete(_ id: UUID) {
        // 先把游標移到上一行，鍵盤才不會收起又彈出
        if focus == id, let i = index(id) {
            focus = i > 0 ? blocks[i - 1].id : (blocks.count > 1 ? blocks[1].id : nil)
        }
        blocks.removeAll { $0.id == id }
        if blocks.isEmpty { blocks = [Block(isScript ? .scene : .text)] }
    }

    private func move(_ id: UUID, by d: Int) {
        guard let i = index(id) else { return }
        let j = i + d
        guard j >= 0, j < blocks.count else { return }
        withAnimation { blocks.swapAt(i, j) }
    }

    private func moveBefore(_ from: UUID, target: UUID) {
        guard from != target, let i = index(from), let t = index(target) else { return }
        let b = blocks.remove(at: i)
        let dest = index(target) ?? t
        withAnimation { blocks.insert(b, at: dest) }
    }

    /// 把新區塊放在目標區塊後面（目標是空的文字區塊就直接取代）。
    private func place(_ new: [Block]) {
        guard !new.isEmpty else { return }
        defer { pendingTarget = nil }
        if let t = pendingTarget ?? focus, let i = index(t) {
            if blocks[i].type == .text && blocks[i].text.isEmpty && new.count == 1 {
                var nb = new[0]
                nb.id = blocks[i].id
                blocks[i] = nb
                return
            }
            blocks.insert(contentsOf: new, at: i + 1)
        } else {
            blocks.append(contentsOf: new)
        }
    }

    private func insert(_ type: BlockType) {
        var nb = Block(type)
        if type == .table { nb.rows = [["", ""], ["", ""]] }
        if type == .cameraPlan { nb.plan = CameraPlan() }
        if type == .storyboard { nb.frames = (0..<3).map { _ in StoryFrame() } }
        place([nb])
        if type != .divider && type != .table && type != .link && type != .cameraPlan && type != .storyboard {
            let nid = nb.id
            DispatchQueue.main.async { focus = blocks.contains { $0.id == nid } ? nid : focus }
        }
    }

    private func addPhotos(_ items: [PhotosPickerItem]) async {
        var new: [Block] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self), let name = PhotoStore.save(data: data) {
                var b = Block(.image)
                b.photo = name
                new.append(b)
            }
        }
        photoItems = []
        place(new)
    }

    /// 辨識圖片區塊裡的文字，加在圖片後面。
    private func recognize(_ id: UUID) {
        guard let i = index(id), let name = blocks[i].photo, let img = PhotoStore.load(name) else { return }
        Task {
            let text = await OCR.recognize(img)
            guard !text.isEmpty, let j = index(id) else { return }
            blocks.insert(Block(.text, text: text), at: j + 1)
        }
    }

    private func applyRef(_ note: Note, mode: String) {
        if mode == "copy" {
            var copied = note.blocksOrLegacy.map { $0.fresh() }
            if !note.headline.isEmpty { copied.insert(Block(.h2, text: note.headline), at: 0) }
            place(copied)
        } else {
            var b = Block(.noteRef, text: note.headline)
            b.refID = note.id
            b.refMode = mode
            place([b])
        }
    }
}
