import SwiftUI
import SwiftData

/// 筆記頁（排版 v2）：搜尋框固定在標題下、專案橫滑卡、抽屜篩選膠囊、卡片牆／清單二選一、右下角玻璃＋。
struct NotesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Note.createdAt, order: .reverse) private var notes: [Note]
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]
    @Query private var projects: [Project]
    @State private var shareURL: URL?

    @AppStorage("lazytodo.notesList") private var listMode = false
    @State private var filterDrawerID: UUID?
    @State private var filterSource: String?
    @State private var search = ""
    @State private var detailNote: Note?
    @State private var showNew = false
    @State private var editingNote: Note?
    @State private var showDrawers = false
    @State private var showPDFImporter = false
    @State private var importing = false
    @State private var importError: String?
    @AppStorage("lazytodo.noteSort") private var sortKey = "created"
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var confirmBulkDelete = false
    @State private var newCamera = false
    @State private var showNewProject = false

    private var sources: [String] {
        Array(Set(notes.filter { !$0.archived }.compactMap { $0.sourceSlug })).sorted()
    }

    private var filtered: [Note] {
        let base = notes.filter { n in
            if n.archived { return false }
            if let s = filterSource, n.sourceSlug != s { return false }
            if let id = filterDrawerID, n.drawer?.id != id { return false }
            let q = search.trimmingCharacters(in: .whitespaces)
            if q.isEmpty { return true }
            return n.text.localizedCaseInsensitiveContains(q)
                || (n.linkTitle ?? "").localizedCaseInsensitiveContains(q)
        }
        let sorted: [Note]
        switch sortKey {
        case "updated": sorted = base.sorted { $0.updatedAt > $1.updatedAt }
        case "title": sorted = base.sorted { $0.headline.localizedStandardCompare($1.headline) == .orderedAscending }
        case "oldest": sorted = base.sorted { $0.createdAt < $1.createdAt }
        default: sorted = base   // 已經是建立時間新到舊
        }
        return sorted.filter { $0.pinned } + sorted.filter { !$0.pinned }
    }

    /// 網址、PDF 用半張卡／檢視器開；其他筆記直接進編輯器。
    private func open(_ n: Note) {
        if selecting {
            if selected.contains(n.id) { selected.remove(n.id) } else { selected.insert(n.id) }
        } else if n.kindRaw == "url" || n.kindRaw == "pdf" {
            detailNote = n
        } else {
            editingNote = n
        }
    }

    @ViewBuilder
    private func noteButton<L: View>(_ n: Note, @ViewBuilder label: () -> L) -> some View {
        if n.isGone { EmptyView() } else { noteButtonBody(n, label: label) }
    }

    private func noteButtonBody<L: View>(_ n: Note, @ViewBuilder label: () -> L) -> some View {
        Button { open(n) } label: {
            label()
                .overlay(alignment: .topTrailing) {
                    if selecting {
                        Image(systemName: selected.contains(n.id) ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(selected.contains(n.id) ? Color.orange : .white.opacity(0.7))
                            .padding(8)
                    } else if n.pinned {
                        Image(systemName: "pin.fill").font(.caption).foregroundStyle(.orange).padding(10)
                    }
                }
        }
        .buttonStyle(.plain)
        .contextMenu { if !selecting { noteMenu(n) } }
    }

    @ViewBuilder private func noteMenu(_ n: Note) -> some View {
        Button {
            if n.kindRaw == "url" || n.kindRaw == "pdf" { detailNote = n } else { editingNote = n }
        } label: { Label("打開", systemImage: "doc.text") }
        Button { n.pinned.toggle(); try? context.save() } label: {
            Label(n.pinned ? "取消置頂" : "置頂", systemImage: n.pinned ? "pin.slash" : "pin")
        }
        Menu {
            ForEach(drawers) { d in Button(d.name) { n.drawer = d; try? context.save() } }
            Button("未分類") { n.drawer = nil; try? context.save() }
        } label: { Label("移到抽屜", systemImage: "tray.and.arrow.down") }
        Menu {
            ForEach(projects.filter { !$0.finished }) { p in Button(p.name) { n.project = p; try? context.save() } }
            Button("不放進專案") { n.project = nil; try? context.save() }
        } label: { Label("放進專案", systemImage: "folder") }
        Button {
            if let u = NoteExport.pdf(n) { shareURL = u }
        } label: { Label("分享 PDF", systemImage: "square.and.arrow.up") }
        MuseNoteShareMenu(note: n)
        Button { n.archived = true; try? context.save() } label: { Label("收起來", systemImage: "archivebox") }
        Button { selecting = true; selected = [n.id] } label: { Label("選取多則", systemImage: "checkmark.circle.badge.plus") }
        Button(role: .destructive) { deleteNotes([n]) } label: { Label("刪除", systemImage: "trash") }
    }

    /// 刪除＝移到「最近刪除」（設定頁可在 30 天內救回）。
    private func deleteNotes(_ ns: [Note]) {
        // 等長按選單收起來再刪，選單的預覽才不會讀到已刪的筆記
        let ctx = context
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NoteTrash.trash(ns, in: ctx) }
    }

    private var selectedNotes: [Note] { notes.filter { selected.contains($0.id) } }

    private func endSelecting() { selecting = false; selected = [] }

    private var selectionBar: some View {
        HStack(spacing: 4) {
            Text("已選 \(selected.count)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary).padding(.leading, 10)
            Spacer()
            Menu {
                ForEach(drawers) { d in Button(d.name) { selectedNotes.forEach { $0.drawer = d }; try? context.save(); endSelecting() } }
            } label: { barIcon("tray.and.arrow.down") }
            Menu {
                ForEach(projects.filter { !$0.finished }) { p in Button(p.name) { selectedNotes.forEach { $0.project = p }; try? context.save(); endSelecting() } }
                Button("不放進專案") { selectedNotes.forEach { $0.project = nil }; try? context.save(); endSelecting() }
            } label: { barIcon("folder") }
            Button { selectedNotes.forEach { $0.pinned = true }; try? context.save(); endSelecting() } label: { barIcon("pin") }
            Button { selectedNotes.forEach { $0.archived = true }; try? context.save(); endSelecting() } label: { barIcon("archivebox") }
            Button { confirmBulkDelete = true } label: { barIcon("trash", color: .red) }
        }
        .disabled(selected.isEmpty)
        .padding(.horizontal, 8)
        .frame(height: 52)
        .glass(Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private func barIcon(_ name: String, color: Color = .white) -> some View {
        Image(systemName: name).font(.system(size: 18, weight: .medium)).foregroundStyle(color).frame(width: 46, height: 44)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    projectStrip
                    chips
                    if listMode { list } else { wall }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 110)   // 右下角的＋不要擋到最後一張卡
            }
            .overlay(alignment: .bottomTrailing) { if !selecting { addButton } }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("筆記")
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜尋筆記、PDF 內文")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showDrawers = true } label: { Image(systemName: "tray.2") }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("排序", selection: $sortKey) {
                            Text("最新建立").tag("created")
                            Text("最近修改").tag("updated")
                            Text("最舊建立").tag("oldest")
                            Text("標題").tag("title")
                        }
                    } label: { Image(systemName: "arrow.up.arrow.down") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { listMode.toggle() } label: {
                        Image(systemName: listMode ? "square.grid.2x2" : "list.bullet")
                    }
                    .accessibilityLabel(listMode ? "切換卡片檢視" : "切換清單檢視")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(selecting ? "完成" : "選取") { if selecting { endSelecting() } else { selecting = true } }
                }
            }
        }
        .sheet(isPresented: $showPDFImporter) {
            PDFPicker { urls in
                showPDFImporter = false
                guard !urls.isEmpty else { return }
                importing = true
                Task {
                    let r = await PDFImport.handle(urls, context: context)
                    importing = false
                    importError = r.error
                    if r.note != nil {
                        listMode = false
                        filterDrawerID = nil
                        filterSource = nil
                    }
                    if let n = r.note, r.error == nil {
                        try? await Task.sleep(nanoseconds: 700_000_000)
                        detailNote = n
                    }
                }
            }
        }
        .museNoteShareAlert()
        .alert("PDF 匯入失敗", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("好") { importError = nil }
        } message: { Text(importError ?? "") }
        .overlay { if importing { ProgressView("匯入 PDF…").padding(20).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
        .sheet(item: $detailNote) { NoteDetailSheet(note: $0) }
        .sheet(isPresented: $showNew) {
            TemplatePickerSheet(drawer: drawers.first { $0.id == filterDrawerID }) { note in
                // 等範本選擇的面板收起來，再開編輯器
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { editingNote = note }
            }
        }
        .fullScreenCover(item: $editingNote) { NoteEditorView(note: $0) }
        .sheet(item: $shareURL) { ActivityView(items: [$0]) }
        .safeAreaInset(edge: .bottom) { if selecting { selectionBar } }
        .confirmationDialog("刪除 \(selected.count) 則筆記？", isPresented: $confirmBulkDelete, titleVisibility: .visible) {
            Button("刪除", role: .destructive) { deleteNotes(selectedNotes); endSelecting() }
        }
        .sheet(isPresented: $showNewProject) { NewProjectSheet() }
        .sheet(isPresented: $showDrawers) {
            NavigationStack { DrawerManagerView() }
        }
    }

    /// 直接新增一則只有機位圖（或分鏡）的筆記，放「拍片」抽屜。
    private func newVisual(_ type: BlockType) {
        var b = Block(type)
        if type == .cameraPlan { b.plan = CameraPlan() }
        if type == .storyboard { b.frames = (0..<3).map { _ in StoryFrame() } }
        let title = type == .cameraPlan ? "機位圖" : "分鏡"
        let note = Note(text: title)
        context.insert(note)
        note.blocks = [b, Block(.text)]
        note.drawer = drawers.with(.film)
        note.iconName = type == .cameraPlan ? "emoji:movie_camera" : "emoji:film_frames"
        try? context.save()
        editingNote = note
    }

    // MARK: 篩選膠囊

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "全部", icon: nil, color: .white, selected: filterDrawerID == nil) {
                    filterDrawerID = nil
                }
                ForEach(drawers) { d in
                    chip(title: "\(d.name) \(count(in: d))", icon: d.icon, color: d.tint, selected: filterDrawerID == d.id) {
                        filterDrawerID = (filterDrawerID == d.id) ? nil : d.id
                    }
                }
                ForEach(sources, id: \.self) { slug in
                    Button { filterSource = (filterSource == slug) ? nil : slug } label: {
                        IconView(ref: IconRef.app(slug), size: 28)
                            .padding(2)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(Color.white, lineWidth: filterSource == slug ? 2 : 0)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Button { showDrawers = true } label: {
                    Text("更多").font(.footnote)
                        .foregroundStyle(Theme.secondary)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func count(in d: Drawer) -> Int {
        notes.filter { !$0.archived && $0.drawer?.id == d.id }.count
    }

    // MARK: 專案橫滑卡

    private var projectStrip: some View {
        let active = projects.filter { !$0.finished && !$0.isGone }.sorted { $0.createdAt > $1.createdAt }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("專案").font(.title3.weight(.bold)).foregroundStyle(.white)
                Spacer()
                NavigationLink { AllProjectsView() } label: {
                    Text("全部 \(projects.filter { !$0.isGone }.count)").font(.subheadline).foregroundStyle(Theme.accent)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(active) { p in
                        NavigationLink { ProjectDetailView(project: p) } label: { ProjectMiniCard(project: p) }
                            .buttonStyle(.plain)
                    }
                    Button { showNewProject = true } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "plus").font(.title3)
                            Text("新專案").font(.caption)
                        }
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 90)
                        .frame(maxHeight: .infinity)
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                    }
                    .buttonStyle(.plain)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: 右下角玻璃＋

    private var addButton: some View {
        Menu {
            Button { showNew = true } label: { Label("新增筆記", systemImage: "square.and.pencil") }
            Button { newVisual(.cameraPlan) } label: { Label("機位圖", systemImage: "camera.viewfinder") }
            Button { newVisual(.storyboard) } label: { Label("分鏡", systemImage: "rectangle.split.3x1") }
            Button { showPDFImporter = true } label: { Label("匯入 PDF", systemImage: "doc.badge.plus") }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(Theme.accent.opacity(0.92), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
                .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
        }
        .accessibilityLabel("新增")
        .accessibilityIdentifier("notes.add")
        .padding(.trailing, 18)
        .padding(.bottom, 16)
    }

    private func chip(title: String, icon: String?, color: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon { IconView(ref: icon, size: 16) }
                Text(title).font(.footnote.weight(.semibold))
            }
            .foregroundStyle(selected ? Color.black : color)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Capsule().fill(selected ? color : Theme.card))
        }
        .buttonStyle(.plain)
    }

    // MARK: 卡片牆（兩欄錯落）

    private var wall: some View {
        let items = filtered
        let left = items.enumerated().filter { $0.offset % 2 == 0 }.map { $0.element }
        let right = items.enumerated().filter { $0.offset % 2 == 1 }.map { $0.element }
        return Group {
            if items.isEmpty {
                emptyView
            } else {
                HStack(alignment: .top, spacing: 12) {
                    column(left)
                    column(right)
                }
            }
        }
    }

    private func column(_ items: [Note]) -> some View {
        LazyVStack(spacing: 12) {
            ForEach(items) { note in
                noteButton(note) { NoteCard(note: note) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    // MARK: 清單（依今天／昨天／本週／更早分段）

    private var list: some View {
        let groups = Dictionary(grouping: filtered) { DateText.section($0.createdAt) }
        return Group {
            if filtered.isEmpty {
                emptyView
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(["今天", "昨天", "本週", "更早"], id: \.self) { key in
                        if let rows = groups[key], !rows.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(key).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                                ForEach(rows) { note in
                                    noteButton(note) { listRow(note) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func listRow(_ note: Note) -> some View {
        HStack(spacing: 12) {
            IconView(ref: note.drawer.displayIcon, size: 30)
                .frame(width: 38, height: 38)
                .background(note.drawer.tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(note.headline).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                Text(note.drawer.displayName + (note.sourceName.map { "・\($0)" } ?? ""))
                    .font(.caption).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.tertiary)
        }
        .padding(10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var emptyView: some View {
        VStack(spacing: 8) {
            IconView(ref: IconRef.emoji("bookmark_tabs"), size: 84)
            Text("還沒有筆記").font(.headline).foregroundStyle(.white)
            Text("到「今日」頁的輸入框，或按右下角 ＋ 新增").font(.footnote).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

// MARK: - 抽屜內頁（像專輯頁）

struct DrawerDetailView: View {
    let drawer: Drawer
    @State private var detailNote: Note?
    @State private var editingNote: Note?

    private func open(_ n: Note) {
        if n.kindRaw == "url" || n.kindRaw == "pdf" { detailNote = n } else { editingNote = n }
    }

    private var sortedNotes: [Note] {
        drawer.notes.filter { !$0.archived }.sorted { $0.createdAt > $1.createdAt }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 26, style: .continuous).fill(drawer.tint.opacity(0.16))
                    RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(drawer.tint.opacity(0.4), lineWidth: 1)
                    IconView(ref: drawer.icon, size: 120)
                }
                .frame(width: 200, height: 200)
                .padding(.top, 8)

                VStack(spacing: 4) {
                    Text(drawer.name).font(.title.weight(.bold)).foregroundStyle(.white)
                    Text("\(drawer.notes.count) 則筆記").font(.footnote).foregroundStyle(Theme.secondary)
                }

                Button {
                    if let n = drawer.notes.randomElement() { open(n) }
                } label: {
                    Label("隨機抽一個", systemImage: "shuffle")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(drawer.tint, in: Capsule())
                        .foregroundStyle(.white)
                }
                .disabled(drawer.notes.isEmpty)
                .opacity(drawer.notes.isEmpty ? 0.4 : 1)

                VStack(spacing: 10) {
                    ForEach(sortedNotes) { note in
                        Button { open(note) } label: { NoteCard(note: note) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 32)
        }
        .background(Theme.bg.ignoresSafeArea())
        .toolbar(.visible, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $detailNote) { NoteDetailSheet(note: $0) }
        .fullScreenCover(item: $editingNote) { NoteEditorView(note: $0) }
    }
}
