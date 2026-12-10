import SwiftUI
import SwiftData
import PhotosUI

/// 區塊編輯器的主體：捲動區（標題區＋區塊列＋底部）、鍵盤上方玻璃工具列、插入面板、引用筆記選擇。
struct BlockEditorSurface<Header: View, Footer: View>: View {
    @Binding var blocks: [Block]
    var isScript = false
    var allowSubpage = true
    var currentNoteID: UUID? = nil
    /// 購物清單：勾選行打「SD卡 450 x2」換行時自動抓出價錢與數量
    var shopping = false
    /// 篩選時先藏起來的區塊（分類篩選、已買收起來）
    var hiddenIDs: Set<UUID> = []
    @ViewBuilder var header: () -> Header
    @ViewBuilder var footer: () -> Footer

    @FocusState private var focus: UUID?
    @Environment(\.modelContext) private var context
    @State private var openProject: Project?
    @State private var showInsert = false
    @State private var showRefPicker = false
    @State private var openRefAfterInsert = false
    @State private var pendingTarget: UUID?
    @State private var showPhotoPicker = false
    @State private var openPhotoAfterInsert = false
    @State private var openIconAfterInsert = false
    @State private var showIconInsertPicker = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var undoStack: [[Block]] = []
    @State private var redoStack: [[Block]] = []
    @State private var lastSnapshot: Date = .distantPast
    @State private var restoring = false

    /// 文字最前面放一個看不見的字元：使用者在行首按刪除鍵時它會被刪掉，我們就知道要「併到上一行」。
    static var sentinel: String { "\u{200B}" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header()

                VStack(alignment: .leading, spacing: 10) {
                    // 用 id 查找綁定（不用 ForEach($blocks)），刪除／合併區塊時才不會索引超出範圍閃退
                    ForEach(blocks.map(\.id).filter { !hiddenIDs.contains($0) }, id: \.self) { id in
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
                            // 把手：點一下出選單（改格式、移動、刪除），按住拖曳排序
                            Menu {
                                let bt = blocks.first { $0.id == id }?.type ?? .text
                                let isText = ![.image, .icon, .cameraPlan, .storyboard, .divider, .link, .noteRef, .table, .subpage, .gear, .audio].contains(bt)
                                if !isText {
                                    EmptyView()
                                } else if isScript {
                                    Button("場景") { setType(.scene, for: id, forceSet: true) }
                                    Button("動作") { setType(.action, for: id, forceSet: true) }
                                    Button("角色") { setType(.character, for: id, forceSet: true) }
                                    Button("對白") { setType(.dialogue, for: id, forceSet: true) }
                                    Button("轉場") { setType(.transition, for: id, forceSet: true) }
                                } else {
                                    Section("改成") {
                                        Button { setType(.h1, for: id, forceSet: true) } label: { Label("大標題", systemImage: "textformat.size.larger") }
                                        Button { setType(.h2, for: id, forceSet: true) } label: { Label("小標題", systemImage: "textformat.size") }
                                        Button { setType(.text, for: id, forceSet: true) } label: { Label("文字", systemImage: "text.alignleft") }
                                        Button { setType(.bullet, for: id, forceSet: true) } label: { Label("項目清單", systemImage: "list.bullet") }
                                        Button { setType(.todo, for: id, forceSet: true) } label: { Label("勾選清單", systemImage: "checkmark.circle") }
                                        Button { setType(.callout, for: id, forceSet: true) } label: { Label("提示框", systemImage: "lightbulb") }
                                        Button { setType(.toggle, for: id, forceSet: true) } label: { Label("收合段落", systemImage: "chevron.right.square") }
                                    }
                                }
                                if isText {
                                Section("文字樣式") {
                                    Button { style(id) { $0.bold = !($0.bold ?? false) } } label: { Label("粗體", systemImage: "bold") }
                                    Button { style(id) { $0.highlight = !($0.highlight ?? false) } } label: { Label("螢光底", systemImage: "highlighter") }
                                    Menu {
                                        ForEach(DrawerColor.allCases, id: \.rawValue) { c in
                                            Button(colorName(c)) { style(id) { $0.colorKey = c.rawValue } }
                                        }
                                        Button("預設白色") { style(id) { $0.colorKey = nil } }
                                    } label: { Label("文字顏色", systemImage: "paintpalette") }
                                }
                                }
                                if let b = blocks.first(where: { $0.id == id }), [.todo, .bullet, .text].contains(b.type), !b.text.isEmpty {
                                    if let pid = b.projectID {
                                        Button {
                                            openProject = (try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == pid })))?.first
                                        } label: { Label("打開專案", systemImage: "folder") }
                                    } else {
                                        Button {
                                            if let i = index(id) { openProject = ProjectOps.convert(block: &blocks[i], context: context) }
                                        } label: { Label("轉成專案", systemImage: "folder.badge.plus") }
                                    }
                                }
                                Button { duplicate(id) } label: { Label("複製一份", systemImage: "plus.square.on.square") }
                                Button { move(id, by: -1) } label: { Label("上移", systemImage: "arrow.up") }
                                Button { move(id, by: 1) } label: { Label("下移", systemImage: "arrow.down") }
                                Button(role: .destructive) { delete(id) } label: { Label("刪除", systemImage: "trash") }
                            } label: {
                                Image(systemName: "line.3.horizontal")
                                    .font(.caption)
                                    .foregroundStyle(Theme.tertiary)
                                    .frame(width: 28, height: 30)
                                    .contentShape(Rectangle())
                            }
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
        // 離開一行時抓價錢（最後一行沒按 Enter 也會抓到）
        .onChange(of: focus) { old, _ in
            if shopping, let o = old, let i = index(o) { applyMoney(i) }
        }
        .safeAreaInset(edge: .bottom) {
            if focus != nil { toolbar }
        }
        .sheet(isPresented: $showInsert, onDismiss: {
            if openRefAfterInsert {
                openRefAfterInsert = false
                showRefPicker = true
            }
            if openIconAfterInsert {
                openIconAfterInsert = false
                showIconInsertPicker = true
            }
            if openPhotoAfterInsert {
                openPhotoAfterInsert = false
                showPhotoPicker = true
            }
        }) {
            InsertPanel(allowSubpage: allowSubpage, isScript: isScript) { type in
                if type == .noteRef { openRefAfterInsert = true } else if type == .image { openPhotoAfterInsert = true } else if type == .icon { openIconAfterInsert = true } else { insert(type) }
                showInsert = false
            }
            .presentationDetents([.medium])
            .presentationBackground(.ultraThinMaterial)
        }
        .sheet(isPresented: $showIconInsertPicker) {
            IconPickerSheet { ref in
                var nb = Block(.icon)
                nb.icon = ref
                place([nb])
            }
        }
        .sheet(item: $openProject) { p in NavigationStack { ProjectDetailView(project: p) }.preferredColorScheme(.dark) }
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
        .onChange(of: blocks) { old, _ in recordUndo(old) }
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
                    Button { undo() } label: { toolIcon("arrow.uturn.backward") }.disabled(undoStack.isEmpty)
                    Button { redo() } label: { toolIcon("arrow.uturn.forward") }.disabled(redoStack.isEmpty)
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
            get: { Self.sentinel + (blocks.first { $0.id == id }?.text ?? "") },
            set: { raw in
                let old = blocks.first { $0.id == id }?.text ?? ""
                if !raw.contains(Self.sentinel) && raw == old {
                    // 行首按了刪除鍵
                    mergeUp(id)
                    return
                }
                handleInput(id, raw.replacingOccurrences(of: Self.sentinel, with: ""))
            }
        )
    }

    /// 行首按刪除：清單／標題先變回一般文字；一般文字併到上一行（空行直接刪掉）。
    private func mergeUp(_ id: UUID) {
        guard let i = index(id) else { return }
        let cur = blocks[i]
        if [.todo, .bullet, .h1, .h2, .callout, .toggle].contains(cur.type) {
            blocks[i].type = .text
            return
        }
        if cur.type == .gear {
            // 連到支出／待辦的器材行不變成文字（要刪請用把手選單）
            if let g = cur.gear, g.expenseID != nil || g.depositExpenseID != nil || g.todoID != nil { return }
            blocks[i].type = .text
            blocks[i].gear = nil
            return
        }
        guard i > 0 else { return }
        let prev = blocks[i - 1]
        let textual: Set<BlockType> = [.h1, .h2, .text, .todo, .bullet, .callout, .toggle,
                                       .scene, .action, .character, .dialogue, .transition]
        if textual.contains(prev.type) {
            let pid = prev.id
            focus = pid
            blocks[i - 1].text += cur.text
            blocks.remove(at: i)
        } else if prev.type == .divider {
            blocks.remove(at: i - 1)
        } else if cur.text.isEmpty {
            focus = nil
            blocks.remove(at: i)
        }
    }

    // MARK: - 復原／重做

    private func recordUndo(_ old: [Block]) {
        guard !restoring else { restoring = false; return }
        // 剛打開時從空白載入內容，不算一步（不然按復原會把整則清空）
        // （畫面先放一個空白區塊、筆記內容晚一點才載入，也一樣不算）
        guard !old.isEmpty else { return }
        if old.count == 1, old[0].text.isEmpty, old[0].plan == nil, old[0].frames == nil, old[0].photo == nil,
           old[0].rows.isEmpty, undoStack.isEmpty { return }
        let now = Date()
        // 連續打字 1.5 秒內算同一步
        if now.timeIntervalSince(lastSnapshot) > 1.5 || old.count != blocks.count {
            undoStack.append(old)
            if undoStack.count > 60 { undoStack.removeFirst() }
            redoStack.removeAll()
        }
        lastSnapshot = now
    }

    private func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(blocks)
        restoring = true
        blocks = prev
        lastSnapshot = .distantPast
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(blocks)
        restoring = true
        blocks = next
        lastSnapshot = .distantPast
    }

    private func nextType(after t: BlockType) -> BlockType {
        switch t {
        case .todo: return .todo
        case .gear: return .gear
        case .bullet: return .bullet
        case .scene: return .action
        case .action: return .action
        case .character: return .dialogue
        case .dialogue: return .character
        case .transition: return .scene
        default: return .text
        }
    }

    /// 購物清單的勾選行：「SD卡 64G 450 x2」→ 名稱 SD卡 64G、價錢 450、數量 2。已經有價錢的不動。
    private func applyMoney(_ i: Int) {
        guard shopping, blocks.indices.contains(i), blocks[i].type == .todo, blocks[i].price == nil else { return }
        let r = MoneyParser.parseLine(blocks[i].text)
        guard let p = r.price, !r.title.isEmpty else { return }
        blocks[i].text = r.title
        blocks[i].price = p
        blocks[i].qty = r.qty
    }

    private func handleInput(_ id: UUID, _ new: String) {
        guard let i = index(id) else { return }
        let type = blocks[i].type

        // 一次貼上多行：每一行各自變成一個區塊（清單就是多個項目）
        let lines = new.components(separatedBy: "\n")
        if lines.count > 2 || (lines.count == 2 && !lines[1].isEmpty && lines[1].count > 1) {
            let listType: BlockType? = (type == .todo || type == .bullet) ? type : nil
            func clean(_ s: String) -> (String, BlockType?) {
                var t = s.trimmingCharacters(in: .whitespaces)
                for (p, bt) in [("- ", BlockType.bullet), ("* ", .bullet), ("• ", .bullet), ("・", .bullet),
                                ("[ ] ", .todo), ("[] ", .todo), ("☐ ", .todo), ("☐", .todo)] where t.hasPrefix(p) {
                    t.removeFirst(p.count); return (t, bt)
                }
                return (t, nil)
            }
            let first = clean(lines[0])
            blocks[i].text = first.0
            if let bt = first.1, type == .text { blocks[i].type = bt }
            applyMoney(i)
            var insertAt = i + 1
            var lastID = blocks[i].id
            for l in lines.dropFirst() {
                let (t, bt) = clean(l)
                if t.isEmpty && listType != nil { continue }
                let nb = Block(listType ?? bt ?? nextType(after: type), text: t)
                blocks.insert(nb, at: insertAt)
                applyMoney(insertAt)
                insertAt += 1
                lastID = nb.id
            }
            DispatchQueue.main.async { focus = lastID }
            return
        }

        // Enter：換下一個區塊
        if let nl = new.firstIndex(of: "\n") {
            let head = String(new[..<nl])
            let tail = String(new[new.index(after: nl)...]).replacingOccurrences(of: "\n", with: " ")
            if (type == .todo || type == .bullet || type == .gear) && head.isEmpty && tail.isEmpty {
                if type == .gear, let g = blocks[i].gear, g.expenseID != nil || g.depositExpenseID != nil || g.todoID != nil {
                    return   // 已經連到支出／待辦的器材行不要直接變成文字
                }
                blocks[i].gear = nil
                blocks[i].type = .text   // 空的清單項目再按 Enter：跳出清單
                blocks[i].text = ""
                return
            }
            blocks[i].text = head
            applyMoney(i)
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

    private func style(_ id: UUID, _ change: (inout Block) -> Void) {
        guard let i = index(id) else { return }
        change(&blocks[i])
    }

    private func colorName(_ c: DrawerColor) -> String {
        switch c {
        case .red: return "紅"
        case .orange: return "橘"
        case .yellow: return "黃"
        case .green: return "綠"
        case .teal: return "青"
        case .blue: return "藍"
        case .purple: return "紫"
        case .pink: return "粉紅"
        case .gray: return "灰"
        }
    }

    private func duplicate(_ id: UUID) {
        guard let i = index(id) else { return }
        blocks.insert(blocks[i].fresh(), at: i + 1)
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
        if type == .gear { nb.gear = GearInfo() }
        place([nb])
        if type != .divider && type != .icon && type != .table && type != .link && type != .cameraPlan && type != .storyboard {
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
