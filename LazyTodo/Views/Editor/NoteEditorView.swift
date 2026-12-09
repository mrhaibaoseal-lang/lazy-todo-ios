import SwiftUI
import SwiftData
import PhotosUI

/// 全螢幕筆記編輯器：封面（玻璃圓形按鈕）、標題、屬性膠囊、區塊內容。
struct NoteEditorView: View {
    @Bindable var note: Note
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]
    @Query private var allNotes: [Note]
    @Query private var allProjects: [Project]

    @State private var title = ""
    @State private var blocks: [Block] = []
    @State private var loaded = false
    @State private var confirmDelete = false
    @State private var deleted = false
    @State private var savingTemplate = false
    @State private var templateName = ""
    @State private var showIconPicker = false
    @State private var coverPhotoPicker = false
    @State private var coverPhotoItem: PhotosPickerItem?


    var body: some View {
        NavigationStack {
            BlockEditorSurface(blocks: $blocks, isScript: note.isScript, allowSubpage: true, currentNoteID: note.id) {
                headerView
            } footer: {
                referencedBy
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: load)
        .sheet(isPresented: $showIconPicker) { IconPickerSheet { note.iconName = $0 } }
        .photosPicker(isPresented: $coverPhotoPicker, selection: $coverPhotoItem, matching: .images)
        .onChange(of: coverPhotoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let name = PhotoStore.save(data: data) {
                    note.coverPhoto = name
                    note.coverStyle = "photo"
                }
                coverPhotoItem = nil
            }
        }
        .onChange(of: blocks) { _, _ in persist() }
        .onChange(of: title) { _, _ in persist() }
        .onDisappear { finish() }
        .alert("存成範本", isPresented: $savingTemplate) {
            TextField("範本名稱", text: $templateName)
            Button("取消", role: .cancel) {}
            Button("存起來") { saveAsTemplate() }
        } message: {
            Text("之後新增筆記時，可以從「我的」範本開始。")
        }
        .confirmationDialog("確定刪除這則筆記？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("刪除", role: .destructive) {
                deleted = true
                note.removeUnusedPhotos(in: context)
                context.delete(note)
                try? context.save()
                dismiss()
            }
        }
    }

    // MARK: - 讀寫

    private func load() {
        guard !loaded else { return }
        loaded = true
        let lines = note.text.components(separatedBy: "\n")
        title = lines.first ?? ""
        if note.hasBlocks {
            blocks = note.blocks
        } else {
            let rest = lines.dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            var photos: [Block] = []
            if note.kindRaw != "url" {
                photos = note.photoFileNames.map { name in
                    var b = Block(.image)
                    b.photo = name
                    return b
                }
            }
            blocks = photos + rest.map { Block(.text, text: $0) }
        }
    }

    private func persist() {
        guard loaded, !deleted else { return }
        note.blocks = blocks
        if note.kindRaw != "url" {
            let names = blocks.filter { $0.type == .image }.compactMap { $0.photo }
            note.photoFileNames = names
            note.kindRaw = names.isEmpty ? "text" : "photo"
        }
        note.text = [title, blocks.plainText].filter { !$0.isEmpty }.joined(separator: "\n")
        note.updatedAt = Date()
    }

    private func saveAsTemplate() {
        let name = templateName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        // 範本只留結構：勾選全部取消，圖片檔不放進範本（避免範本和筆記共用檔案）
        var copy = blocks.map { $0.fresh() }
        for i in copy.indices {
            copy[i].checked = false
            if copy[i].type == .image { copy[i].photo = nil }
        }
        copy.removeAll { $0.type == .image }
        let t = UserTemplate(name: name, icon: note.iconName ?? note.drawer.displayIcon, summary: "",
                             blocks: copy, isScript: note.isScript, drawerName: note.drawer?.name)
        context.insert(t)
        try? context.save()
    }

    private func finish() {
        guard !deleted else { return }
        persist()
        let empty = note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if empty && note.allPhotoNames.isEmpty {
            context.delete(note)
        } else {
            createTodoIfDated()
        }
        try? context.save()
        WidgetSync.refresh(context)
    }

    /// 內容裡出現日期，自動變待辦（只在離開編輯器時建立，避免打到一半抓錯）。
    private func createTodoIfDated() {
        guard !note.convertedToTodo, let p = DateParser.parse(note.text) else { return }
        let todo = TodoItem(title: String((title.isEmpty ? note.headline : title).prefix(40)), dueDate: p.date, hasTime: p.hasTime)
        todo.sourceNoteID = note.id
        context.insert(todo)
        note.dueDate = p.date
        note.convertedToTodo = true
    }

    // MARK: - 標題區

    private var headerView: some View {
        VStack(alignment: .leading, spacing: 14) {
            cover
            HStack(alignment: .top, spacing: 10) {
                Button { showIconPicker = true } label: {
                    IconView(ref: note.iconName ?? note.drawer.displayIcon, size: 40)
                }
                .buttonStyle(.plain)
                TextField("標題", text: $title, axis: .vertical)
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
            }
            chips
        }
    }

    private var coverBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(LinearGradient(colors: [note.coverTint, note.coverTint.opacity(0.35)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            if note.coverStyle == "photo", let name = note.coverPhoto, let img = PhotoStore.load(name, thumb: false) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: 130)
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            } else if note.coverStyle == "icon" {
                IconView(ref: note.iconName ?? note.drawer.displayIcon, size: 96)
            }
        }
    }

    private var cover: some View {
        coverBackground
        .frame(height: 130)
        .overlay(alignment: .topLeading) {
            glassButton("chevron.left") { dismiss() }.padding(12)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 10) {
                Menu {
                    Menu("封面顏色") {
                        ForEach(DrawerColor.allCases, id: \.rawValue) { c in
                            Button(c.rawValue) { note.coverColorKey = c.rawValue }
                        }
                        Button("跟著抽屜") { note.coverColorKey = nil }
                    }
                    Menu("封面樣式") {
                        Button { note.coverStyle = nil } label: { Label("純色", systemImage: "square.fill") }
                        Button { note.coverStyle = "icon" } label: { Label("大張圖示", systemImage: "face.smiling") }
                        Button { coverPhotoPicker = true } label: { Label("照片…", systemImage: "photo") }
                    }
                    Button { showIconPicker = true } label: { Label("更換圖示", systemImage: "face.smiling") }
                    if note.iconName != nil {
                        Button { note.iconName = nil } label: { Label("圖示跟著抽屜", systemImage: "arrow.uturn.backward") }
                    }
                    Button {
                        templateName = title
                        savingTemplate = true
                    } label: { Label("存成範本", systemImage: "square.on.square") }
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("刪除筆記", systemImage: "trash")
                    }
                } label: {
                    glassLabel("ellipsis")
                }
                Button {
                    dismiss()
                } label: {
                    Text("完成")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 38)
                        .background(Theme.accent, in: Capsule())
                }
            }
            .padding(12)
        }
    }

    private func glassButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { glassLabel(icon) }
    }

    private func glassLabel(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .glass(Circle())
    }

    private var chips: some View {
        let progress = blocks.todoProgress
        let parsed = DateParser.parse([title, blocks.plainText].joined(separator: "\n"))
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(drawers) { d in
                        Button { note.drawer = d } label: { IconLabel(title: d.name, ref: d.icon) }
                    }
                    Button { note.drawer = nil } label: { Label("未分類", systemImage: "tray") }
                } label: {
                    chip(note.drawer.displayName, icon: note.drawer.displayIcon, color: note.drawer.tint)
                }
                Menu {
                    ForEach(allProjects.filter { !$0.finished }.sorted { $0.lastActivity > $1.lastActivity }) { p in
                        Button { note.project = p } label: { IconLabel(title: p.name, ref: p.icon) }
                    }
                    Button { note.project = nil } label: { Label("不放進專案", systemImage: "xmark") }
                } label: {
                    chip(note.project?.name ?? "專案", icon: note.project?.icon ?? "sf:folder",
                         color: note.project == nil ? Theme.secondary : Color.purple)
                }
                if let p = parsed {
                    chip(DateText.mdE(p.date), icon: "sf:calendar", color: .orange)
                }
                if progress.total > 0 {
                    chip("\(progress.done)/\(progress.total)", icon: "sf:checkmark.circle", color: Theme.accent)
                }
            }
        }
    }

    private func chip(_ text: String, icon: String, color: Color) -> some View {
        HStack(spacing: 5) {
            IconView(ref: icon, size: 16)
            Text(text).font(.footnote.weight(.semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(color.opacity(0.18), in: Capsule())
    }

    // MARK: - 被哪些筆記引用

    @ViewBuilder
    private var referencedBy: some View {
        let refs = ReferenceIndex.referencing(note, in: allNotes)
        if !refs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("被這些筆記引用").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                ForEach(refs) { r in
                    Label(r.headline.isEmpty ? "（無標題）" : r.headline, systemImage: "arrow.turn.up.left")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

/// 子頁面編輯（只開一層）。
struct SubpageEditor: View {
    @Binding var block: Block

    var body: some View {
        BlockEditorSurface(blocks: $block.children, allowSubpage: false) {
            TextField("子頁面標題", text: $block.text, axis: .vertical)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white)
                .padding(.top, 8)
        } footer: {
            EmptyView()
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}
