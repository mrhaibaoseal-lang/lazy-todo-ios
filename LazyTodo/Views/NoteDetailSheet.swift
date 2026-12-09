import SwiftUI
import SwiftData

/// 內頁 E2：從下面滑出的半張卡，上排大按鈕，下面是內容。
struct NoteDetailSheet: View {
    @Bindable var note: Note
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]

    @State private var confirmDelete = false

    private var isPlace: Bool { note.drawer?.name.contains("想去") ?? false }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    drawerMenu

                    TextField("寫點什麼…", text: $note.text, axis: .vertical)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .onChange(of: note.text) { _, _ in note.updatedAt = Date() }

                    actionRow

                    if let u = note.url {
                        Button { openURL(u) } label: {
                            HStack {
                                Image(systemName: "link")
                                Text(u.absoluteString).lineLimit(1)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                            }
                            .font(.footnote)
                            .padding(12)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.secondary)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        row("calendar", "收進來：\(DateText.mdE(note.createdAt)) \(DateText.time(note.createdAt))")
                        if let due = note.dueDate {
                            row("checklist", "日期：\(DateText.mdE(due))（已自動排進待辦）")
                        } else if !note.convertedToTodo {
                            Button { convertToTodo() } label: {
                                Label("變成待辦", systemImage: "checklist")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                    }

                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("刪除這則筆記", systemImage: "trash").font(.footnote)
                    }
                    .padding(.top, 8)
                }
                .padding(18)
            }
            .background(Theme.bg.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { try? context.save(); dismiss() }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("確定刪除這則筆記？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("刪除", role: .destructive) {
                    context.delete(note)
                    try? context.save()
                    dismiss()
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }

    private var drawerMenu: some View {
        Menu {
            ForEach(drawers) { d in
                Button {
                    note.drawer = d
                    try? context.save()
                } label: {
                    Label(d.name, systemImage: d.icon)
                }
            }
            Button {
                note.drawer = nil
                try? context.save()
            } label: {
                Label("未分類", systemImage: "tray")
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: note.drawer.displayIcon)
                Text(note.drawer.displayName)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(note.drawer.tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(note.drawer.tint.opacity(0.18), in: Capsule())
        }
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            actionButton(isPlace ? "去過了" : "已處理",
                         note.visited ? "checkmark.circle.fill" : "checkmark.circle",
                         active: note.visited) {
                note.visited.toggle()
                try? context.save()
            }
            actionButton("地圖", "map", active: false) {
                if let u = mapsURL { openURL(u) }
            }
            if note.url != nil {
                actionButton("原貼文", "arrow.up.right.square", active: false) {
                    if let u = note.url { openURL(u) }
                }
            }
            ShareLink(item: shareText) {
                actionLabel("分享", "square.and.arrow.up", active: false)
            }
            .buttonStyle(.plain)
        }
    }

    private func actionButton(_ title: String, _ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { actionLabel(title, icon, active: active) }
            .buttonStyle(.plain)
    }

    private func actionLabel(_ title: String, _ icon: String, active: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title3)
            Text(title).font(.caption2.weight(.semibold))
        }
        .foregroundStyle(active ? Color.green : Color.white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func row(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(Theme.secondary)
            Text(text).font(.footnote).foregroundStyle(Theme.secondary)
        }
    }

    private var shareText: String {
        note.url?.absoluteString ?? note.text
    }

    private var mapsURL: URL? {
        let q = note.headline.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return URL(string: "http://maps.apple.com/?q=\(q)")
    }

    private func convertToTodo() {
        let todo = TodoItem(title: String(note.headline.prefix(40)))
        todo.sourceNoteID = note.id
        context.insert(todo)
        note.convertedToTodo = true
        try? context.save()
        WidgetSync.refresh(context)
    }
}

/// 新增筆記：先猜抽屜，使用者可以改。
struct NewNoteSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]

    @State private var text = ""
    @State private var chosen: Drawer?
    @State private var manuallyChosen = false
    @FocusState private var focused: Bool

    private var guessed: Drawer? {
        manuallyChosen ? chosen : DrawerGuesser.guess(text: text, url: LinkTools.firstURL(in: text), drawers: drawers)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                TextEditor(text: $text)
                    .focused($focused)
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .frame(minHeight: 160)

                Menu {
                    ForEach(drawers) { d in
                        Button {
                            chosen = d
                            manuallyChosen = true
                        } label: { Label(d.name, systemImage: d.icon) }
                    }
                    Button {
                        chosen = nil
                        manuallyChosen = true
                    } label: { Label("未分類", systemImage: "tray") }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: guessed.displayIcon)
                        Text(manuallyChosen ? guessed.displayName : "猜：\(guessed.displayName)")
                        Image(systemName: "chevron.up.chevron.down").font(.caption2)
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(guessed.tint)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(guessed.tint.opacity(0.18), in: Capsule())
                }

                Text("文字裡有日期（例如「週五」「12/25」）會自動排進待辦。")
                    .font(.caption)
                    .foregroundStyle(Theme.secondary)
                Spacer()
            }
            .padding(18)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("新增筆記")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("儲存") { save() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear { focused = true }
        }
        .preferredColorScheme(.dark)
    }

    private func save() {
        let outcome = Capture.save(text: text, in: context)
        if manuallyChosen, let note = outcome.note {
            note.drawer = chosen
            try? context.save()
        }
        WidgetSync.refresh(context)
        dismiss()
    }
}
