import SwiftUI
import SwiftData

enum NotesMode: String, CaseIterable, Identifiable {
    case card = "卡片", list = "清單", drawer = "抽屜", project = "專案"
    var id: String { rawValue }
}

/// 筆記牆 B：深色兩欄錯落卡片；上方切換卡片／清單／抽屜，下面抽屜篩選膠囊。
struct NotesView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Note.createdAt, order: .reverse) private var notes: [Note]
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]

    @State private var mode: NotesMode = .card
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

    private var sources: [String] {
        Array(Set(notes.filter { !$0.archived }.compactMap { $0.sourceSlug })).sorted()
    }

    private var filtered: [Note] {
        notes.filter { n in
            if n.archived { return false }
            if let s = filterSource, n.sourceSlug != s { return false }
            if let id = filterDrawerID, n.drawer?.id != id { return false }
            let q = search.trimmingCharacters(in: .whitespaces)
            if q.isEmpty { return true }
            return n.text.localizedCaseInsensitiveContains(q)
                || (n.linkTitle ?? "").localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("顯示方式", selection: $mode) {
                        ForEach(NotesMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if mode != .drawer && mode != .project { chips }

                    switch mode {
                    case .card: wall
                    case .list: list
                    case .drawer: drawerGrid
                    case .project: ProjectsListView()
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 32)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("筆記")
            .searchable(text: $search, prompt: "搜尋筆記")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showDrawers = true } label: { Image(systemName: "tray.2") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showNew = true } label: { Label("新增筆記", systemImage: "square.and.pencil") }
                        Button { showPDFImporter = true } label: { Label("匯入 PDF", systemImage: "doc.badge.plus") }
                    } label: { Image(systemName: "plus.circle.fill") }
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
                        mode = .card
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
        .sheet(isPresented: $showDrawers) {
            NavigationStack { DrawerManagerView() }
        }
    }

    // MARK: 篩選膠囊

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "全部", icon: nil, color: .white, selected: filterDrawerID == nil) {
                    filterDrawerID = nil
                }
                ForEach(drawers) { d in
                    chip(title: d.name, icon: d.icon, color: d.tint, selected: filterDrawerID == d.id) {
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
            }
        }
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
                Button { detailNote = note } label: { NoteCard(note: note) }
                    .buttonStyle(.plain)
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
                                    Button { detailNote = note } label: { listRow(note) }
                                        .buttonStyle(.plain)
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

    // MARK: 抽屜

    private var drawerGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], spacing: 18) {
            ForEach(drawers) { d in
                NavigationLink { DrawerDetailView(drawer: d) } label: {
                    DrawerTile(drawer: d, size: 150)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var emptyView: some View {
        VStack(spacing: 8) {
            IconView(ref: IconRef.emoji("bookmark_tabs"), size: 84)
            Text("還沒有筆記").font(.headline).foregroundStyle(.white)
            Text("到「今日」頁的輸入框，或按右上角 ＋ 新增").font(.footnote).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

// MARK: - 抽屜內頁（像專輯頁）

struct DrawerDetailView: View {
    let drawer: Drawer
    @State private var detailNote: Note?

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
                    detailNote = drawer.notes.randomElement()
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
                        Button { detailNote = note } label: { NoteCard(note: note) }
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
    }
}
