import SwiftUI
import SwiftData

/// 內頁 E2：從下面滑出的半張卡，上排大按鈕，下面是內容。
struct NoteDetailSheet: View {
    @Bindable var note: Note
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]
    @Query private var allNotes: [Note]

    @State private var confirmDelete = false
    @State private var editing = false

    private var isPlace: Bool { note.drawer?.name.contains("想去") ?? false }

    var body: some View {
        if note.kindRaw == "pdf" {
            PDFViewerScreen(note: note)
        } else {
            regularBody
        }
    }

    @ViewBuilder
    private var regularBody: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    drawerMenu

                    if note.hasBlocks {
                        Text(note.headline.isEmpty ? "（無標題）" : note.headline)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                        ReadOnlyBlocks(blocks: note.blocks)
                    } else {
                        ForEach(note.photoFileNames, id: \.self) { n in
                            PhotoView(name: n, thumb: false)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        TextField("寫點什麼…", text: $note.text, axis: .vertical)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .onChange(of: note.text) { _, _ in note.updatedAt = Date() }
                    }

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

                    referencedBy

                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("刪除這則筆記", systemImage: "trash").font(.footnote)
                    }
                    .padding(.top, 8)
                }
                .padding(18)
            }
            .background(Theme.bg.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { editing = true } label: { Label("編輯", systemImage: "square.and.pencil") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { try? context.save(); dismiss() }
                }
            }
            .fullScreenCover(isPresented: $editing) { NoteEditorView(note: note) }
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("確定刪除這則筆記？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("刪除", role: .destructive) {
                    note.removeUnusedPhotos(in: context)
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

    @ViewBuilder
    private var referencedBy: some View {
        let refs = ReferenceIndex.referencing(note, in: allNotes)
        if !refs.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("被這些筆記引用").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                ForEach(refs) { r in
                    Label(r.headline.isEmpty ? "（無標題）" : r.headline, systemImage: "arrow.turn.up.left")
                        .font(.subheadline).foregroundStyle(.white)
                }
            }
        }
    }

    private var drawerMenu: some View {
        Menu {
            ForEach(drawers) { d in
                Button {
                    note.drawer = d
                    try? context.save()
                } label: {
                    IconLabel(title: d.name, ref: d.icon)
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
                IconView(ref: note.drawer.displayIcon, size: 20)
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
