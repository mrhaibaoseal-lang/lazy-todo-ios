import SwiftUI
import SwiftData

/// 抽屜管理：新增、刪除（筆記搬到別的抽屜）、改名、換圖示顏色、拖曳排序、自動歸類關鍵字。
struct DrawerManagerView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]

    @State private var pendingDelete: Drawer?
    @State private var newDrawer: Drawer?

    var body: some View {
        List {
            Section {
                ForEach(drawers) { d in
                    NavigationLink {
                        DrawerEditView(drawer: d)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: d.icon)
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(d.tint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Text(d.name)
                            Spacer()
                            Text("\(d.notes.count)").foregroundStyle(.secondary)
                        }
                    }
                }
                .onMove(perform: move)
                .onDelete { offsets in
                    if let i = offsets.first { pendingDelete = drawers[i] }
                }
            } footer: {
                Text("按右上角「編輯」可以拖曳排序、刪除。刪除抽屜時，筆記不會被刪掉，會搬到你選的抽屜。")
            }
        }
        .navigationTitle("管理抽屜")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { Button("完成") { dismiss() } }
            ToolbarItemGroup(placement: .topBarTrailing) {
                EditButton()
                Button(action: addDrawer) { Image(systemName: "plus") }
            }
        }
        .sheet(item: $pendingDelete) { d in
            DeleteDrawerSheet(drawer: d)
                .presentationDetents([.medium])
        }
        .sheet(item: $newDrawer) { d in
            NavigationStack { DrawerEditView(drawer: d, isNew: true) }
        }
    }

    private func move(from: IndexSet, to: Int) {
        var arr = drawers
        arr.move(fromOffsets: from, toOffset: to)
        for (i, d) in arr.enumerated() { d.sortIndex = i }
        try? context.save()
    }

    private func addDrawer() {
        let d = Drawer(name: "新抽屜", icon: "folder", colorKey: "blue", sortIndex: drawers.count)
        context.insert(d)
        try? context.save()
        newDrawer = d
    }
}

struct DeleteDrawerSheet: View {
    let drawer: Drawer
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]
    @State private var destinationID: UUID?

    private var others: [Drawer] { drawers.filter { $0.id != drawer.id } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("「\(drawer.name)」裡有 \(drawer.notes.count) 則筆記。")
                    if drawer.notes.count > 0 {
                        Picker("筆記搬到", selection: $destinationID) {
                            Text("未分類").tag(UUID?.none)
                            ForEach(others) { d in Text(d.name).tag(Optional(d.id)) }
                        }
                    }
                }
                Section {
                    Button("刪除抽屜", role: .destructive) { delete() }
                }
            }
            .navigationTitle("刪除抽屜")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func delete() {
        let target = others.first { $0.id == destinationID }
        for n in drawer.notes { n.drawer = target }
        context.delete(drawer)
        for (i, d) in others.enumerated() { d.sortIndex = i }
        try? context.save()
        dismiss()
    }
}

struct DrawerEditView: View {
    @Bindable var drawer: Drawer
    var isNew = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    private let icons = [
        "tray", "calendar.badge.clock", "fork.knife", "film", "wand.and.stars", "lightbulb",
        "doc.text", "cart", "folder", "star", "heart", "book", "graduationcap", "camera",
        "music.note", "gamecontroller", "airplane", "gift", "briefcase", "paintbrush",
        "figure.run", "pawprint", "leaf", "bolt"
    ]

    private var keywordsText: Binding<String> {
        Binding(
            get: { drawer.keywords.joined(separator: "、") },
            set: { text in
                drawer.keywords = text
                    .components(separatedBy: CharacterSet(charactersIn: "、,，\n"))
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
        )
    }

    var body: some View {
        Form {
            Section("名稱") {
                TextField("抽屜名稱", text: $drawer.name)
            }
            Section("顏色") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 14) {
                    ForEach(DrawerColor.allCases, id: \.rawValue) { c in
                        Circle()
                            .fill(c.color)
                            .frame(width: 34, height: 34)
                            .overlay(Circle().stroke(Color.white, lineWidth: drawer.colorKey == c.rawValue ? 3 : 0))
                            .onTapGesture { drawer.colorKey = c.rawValue }
                    }
                }
                .padding(.vertical, 6)
            }
            Section("圖示") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 14) {
                    ForEach(icons, id: \.self) { name in
                        Image(systemName: name)
                            .font(.title3)
                            .frame(width: 40, height: 40)
                            .foregroundStyle(drawer.icon == name ? Color.white : Color.secondary)
                            .background(drawer.icon == name ? drawer.tint : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .onTapGesture { drawer.icon = name }
                    }
                }
                .padding(.vertical, 6)
            }
            Section {
                TextField("用「、」分開，例如：咖啡、餐廳", text: keywordsText, axis: .vertical)
            } header: {
                Text("自動歸類關鍵字")
            } footer: {
                Text("收進來的內容有這些字，就會先猜放這個抽屜。")
            }
        }
        .navigationTitle(isNew ? "新抽屜" : "編輯抽屜")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isNew {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { try? context.save(); dismiss() }
                }
            }
        }
        .onDisappear { try? context.save() }
    }
}
