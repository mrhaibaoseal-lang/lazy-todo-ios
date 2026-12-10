import SwiftUI
import SwiftData

// MARK: - 插入面板（＋ 或打「/」）

struct InsertPanel: View {
    var allowSubpage: Bool
    var isScript: Bool
    var onPick: (BlockType) -> Void

    @State private var query = ""

    private struct Item: Identifiable {
        let id: String
        let name: String
        let icon: String
        let type: BlockType?
        let keywords: String
    }

    private var items: [Item] {
        var list: [Item] = [
            Item(id: "h1", name: "大標題", icon: "textformat.size.larger", type: .h1, keywords: "標題 h1 大"),
            Item(id: "h2", name: "小標題", icon: "textformat.size", type: .h2, keywords: "標題 h2 小"),
            Item(id: "todo", name: "勾選清單", icon: "checkmark.circle", type: .todo, keywords: "勾選 待辦 todo check"),
            Item(id: "gear", name: "器材", icon: "camera", type: .gear, keywords: "器材 器材單 裝箱 借 租 gear"),
            Item(id: "bullet", name: "項目清單", icon: "list.bullet", type: .bullet, keywords: "清單 項目 list"),
            Item(id: "toggle", name: "收合段落", icon: "chevron.right.square", type: .toggle, keywords: "收合 摺疊 toggle"),
            Item(id: "callout", name: "提示框", icon: "lightbulb", type: .callout, keywords: "提示 底色 callout"),
            Item(id: "table", name: "表格", icon: "tablecells", type: .table, keywords: "表格 table"),
            Item(id: "link", name: "網址預覽", icon: "link", type: .link, keywords: "網址 連結 link url"),
            Item(id: "ref", name: "引用筆記", icon: "at", type: .noteRef, keywords: "引用 筆記 at"),
            Item(id: "divider", name: "分隔線", icon: "minus", type: .divider, keywords: "分隔 線 divider"),
        ]
        if allowSubpage {
            list.append(Item(id: "sub", name: "子頁面", icon: "doc.text", type: .subpage, keywords: "子頁面 頁面 page"))
        }
        // 之後的階段才有：先顯示成灰色
        list.append(Item(id: "icon", name: "內建圖示", icon: "face.smiling", type: .icon, keywords: "圖示 貼圖 表情 emoji icon 貼紙 sticker"))
        list.append(Item(id: "img", name: "圖片", icon: "photo", type: .image, keywords: "圖片 照片 截圖 image"))
        list.append(Item(id: "cam", name: "機位圖", icon: "camera.viewfinder", type: .cameraPlan, keywords: "機位 畫板 camera"))
        list.append(Item(id: "story", name: "分鏡格", icon: "rectangle.split.3x1", type: .storyboard, keywords: "分鏡 storyboard"))
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return list }
        return list.filter { $0.name.lowercased().contains(q) || $0.keywords.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary)
                TextField("搜尋區塊，例如「勾」", text: $query)
            }
            .padding(12)
            .glass(Capsule())

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                ForEach(items) { item in
                    Button {
                        if let t = item.type { onPick(t) }
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: item.icon)
                                .font(.system(size: 22))
                                .frame(width: 54, height: 54)
                                .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            Text(item.name).font(.caption2).lineLimit(1)
                            if item.type == nil {
                                Text("之後").font(.system(size: 9)).foregroundStyle(Theme.tertiary)
                            }
                        }
                        .foregroundStyle(.white)
                        .opacity(item.type == nil ? 0.35 : 1)
                    }
                    .buttonStyle(.plain)
                    .disabled(item.type == nil)
                }
            }

            Spacer(minLength: 0)
            Text("小技巧：打「# 」大標題、「- 」清單、「[] 」勾選、「> 」收合、「@」引用筆記、貼上網址自動變預覽卡")
                .font(.caption2)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(18)
        .preferredColorScheme(.dark)
    }
}

// MARK: - 選擇要引用的筆記

struct RefPickerSheet: View {
    var excluding: UUID?
    var onPick: (Note, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Note.updatedAt, order: .reverse) private var notes: [Note]
    @State private var query = ""
    @State private var chosen: Note?

    private var filtered: [Note] {
        notes.filter { n in
            if n.id == excluding { return false }
            let q = query.trimmingCharacters(in: .whitespaces)
            return q.isEmpty || n.text.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(filtered) { n in
                    Button { chosen = n } label: {
                        HStack(spacing: 12) {
                            IconView(ref: n.drawer.displayIcon, size: 28)
                                .frame(width: 34, height: 34)
                                .background(n.drawer.tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(n.headline.isEmpty ? "（無標題）" : n.headline).foregroundStyle(.white).lineLimit(1)
                                Text(n.drawer.displayName).font(.caption).foregroundStyle(Theme.secondary)
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "搜尋要引用的筆記")
            .navigationTitle("引用筆記")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
            }
            .confirmationDialog(
                "怎麼放進來？",
                isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
                titleVisibility: .visible
            ) {
                Button("同步顯示（兩邊一起更新）") { if let n = chosen { onPick(n, "sync") } }
                Button("只放連結") { if let n = chosen { onPick(n, "link") } }
                Button("複製一份") { if let n = chosen { onPick(n, "copy") } }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - 範本選擇（左右滑大卡片）

struct TemplatePickerSheet: View {
    var drawer: Drawer?
    var onCreate: (Note) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]
    @Query(sort: \UserTemplate.createdAt) private var userTemplates: [UserTemplate]
    @State private var selected: String?
    @State private var renaming: UserTemplate?
    @State private var iconTarget: UserTemplate?
    @State private var renameText = ""

    private var allTemplates: [NoteTemplate] {
        let mine = userTemplates.map { u in
            NoteTemplate(id: "u-\(u.id.uuidString)", name: u.name, icon: u.icon,
                         summary: u.summary.isEmpty ? "我的範本" : u.summary,
                         drawerNames: u.drawerName.map { [$0] } ?? [],
                         isScript: u.isScript, isUser: true) { u.blocks.map { $0.fresh() } }
        }
        let blank = NoteTemplate.all.filter { $0.id == "blank" }
        return NoteTemplate.all.filter { $0.id != "blank" } + mine + blank
    }

    private var ordered: [NoteTemplate] {
        let all = allTemplates
        let rec = all.filter { t in
            guard let d = drawer else { return false }
            return t.drawerNames.contains(d.name)
        }
        let recIDs = Set(rec.map { $0.id })
        return rec + all.filter { !recIDs.contains($0.id) }
    }

    private func userTemplate(for t: NoteTemplate) -> UserTemplate? {
        userTemplates.first { "u-\($0.id.uuidString)" == t.id }
    }

    private func isRecommended(_ t: NoteTemplate) -> Bool {
        guard let d = drawer else { return false }
        return t.drawerNames.contains(d.name)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 16) {
                        ForEach(ordered) { t in
                            card(t).id(t.id)
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 40)
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $selected)

                Button {
                    if let t = ordered.first(where: { $0.id == selected }) ?? ordered.first { create(t) }
                } label: {
                    Text("用這個範本")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.accent, in: Capsule())
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("選範本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("空白") {
                        if let t = allTemplates.first(where: { $0.id == "blank" }) { create(t) }
                    }
                }
            }
            .onAppear { if selected == nil { selected = ordered.first?.id } }
            .sheet(item: $iconTarget) { u in
                IconPickerSheet { u.icon = $0; try? context.save() }
            }
            .alert("重新命名範本", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("範本名稱", text: $renameText)
                Button("取消", role: .cancel) { renaming = nil }
                Button("儲存") {
                    let n = renameText.trimmingCharacters(in: .whitespaces)
                    if let u = renaming, !n.isEmpty { u.name = n; try? context.save() }
                    renaming = nil
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func card(_ t: NoteTemplate) -> some View {
        let tint = (drawer?.tint ?? Theme.accent)
        let outline = t.make().filter { $0.type == .h2 || $0.type == .scene }.map { $0.text }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                IconView(ref: t.icon, size: 96)
                Spacer()
                if t.isUser {
                    Text("我的").font(.caption.weight(.bold))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color.white.opacity(0.25), in: Capsule())
                }
                if isRecommended(t) {
                    Text("推薦").font(.caption.weight(.bold))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Color.white.opacity(0.25), in: Capsule())
                }
            }
            Spacer(minLength: 0)
            Text(t.name).font(.title2.weight(.bold)).foregroundStyle(.white)
            Text(t.summary).font(.footnote).foregroundStyle(.white.opacity(0.8))
            if !outline.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(outline, id: \.self) { Text("・" + $0).font(.caption).foregroundStyle(.white.opacity(0.7)) }
                }
            }
        }
        .padding(20)
        .frame(width: 270, height: 380, alignment: .topLeading)
        .background(
            LinearGradient(colors: [tint, tint.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
        .contextMenu {
            if let u = userTemplate(for: t) {
                Button { renameText = u.name; renaming = u } label: { Label("重新命名", systemImage: "pencil") }
                Button { iconTarget = u } label: { Label("更換圖示", systemImage: "face.smiling") }
                Button(role: .destructive) {
                    context.delete(u)
                    try? context.save()
                    selected = ordered.first?.id
                } label: { Label("刪除範本", systemImage: "trash") }
            }
        }
    }

    private func create(_ t: NoteTemplate) {
        let blocks = t.make()
        let title = t.id == "blank" ? "" : t.name
        let note = Note(text: title)
        context.insert(note)
        note.blocks = blocks
        note.isScript = t.isScript
        note.drawer = drawer ?? drawers.first { t.drawerNames.contains($0.name) }
        note.text = ([title, blocks.plainText].filter { !$0.isEmpty }).joined(separator: "\n")
        try? context.save()
        dismiss()
        onCreate(note)
    }
}
