import SwiftUI
import SwiftData

/// 一個搜尋框同時搜待辦、專案（含里程碑）、筆記（含 PDF 文字）。
struct SearchAllView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \TodoItem.createdAt, order: .reverse) private var todos: [TodoItem]
    @Query(sort: \Project.createdAt, order: .reverse) private var projects: [Project]
    @Query(sort: \Note.updatedAt, order: .reverse) private var notes: [Note]

    @State private var query = ""
    @State private var openTodo: TodoItem?
    @State private var openProject: Project?
    @State private var openNote: Note?
    @State private var editNote: Note?
    @FocusState private var focused: Bool

    private var q: String { query.trimmingCharacters(in: .whitespaces) }

    private var todoHits: [TodoItem] {
        guard !q.isEmpty else { return [] }
        return todos.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.notes.localizedCaseInsensitiveContains(q) }
    }

    private var projectHits: [Project] {
        guard !q.isEmpty else { return [] }
        return projects.filter { p in
            p.name.localizedCaseInsensitiveContains(q) || p.milestones.contains { $0.title.localizedCaseInsensitiveContains(q) }
        }
    }

    private var noteHits: [Note] {
        guard !q.isEmpty else { return [] }
        return notes.filter { $0.text.localizedCaseInsensitiveContains(q) || ($0.linkTitle ?? "").localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                if q.isEmpty {
                    Text("輸入關鍵字，一次找待辦、專案、筆記（PDF 裡的字也找得到）")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                } else if todoHits.isEmpty && projectHits.isEmpty && noteHits.isEmpty {
                    Text("找不到「\(q)」").foregroundStyle(Theme.secondary)
                }
                if !todoHits.isEmpty {
                    Section("待辦（\(todoHits.count)）") {
                        ForEach(todoHits.prefix(30)) { t in
                            Button { openTodo = t } label: {
                                HStack {
                                    Image(systemName: t.isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(Theme.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(t.title).foregroundStyle(.white).strikethrough(t.isDone)
                                        if let d = t.dueDate { Text(DateText.mdE(d)).font(.caption).foregroundStyle(Theme.secondary) }
                                    }
                                }
                            }
                        }
                    }
                }
                if !projectHits.isEmpty {
                    Section("專案（\(projectHits.count)）") {
                        ForEach(projectHits.prefix(20)) { p in
                            Button { openProject = p } label: {
                                HStack {
                                    IconView(ref: p.icon, size: 24)
                                    Text(p.name).foregroundStyle(.white)
                                }
                            }
                        }
                    }
                }
                if !noteHits.isEmpty {
                    Section("筆記（\(noteHits.count)）") {
                        ForEach(noteHits.prefix(50)) { n in
                            Button {
                                if n.kindRaw == "url" || n.kindRaw == "pdf" { openNote = n } else { editNote = n }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(n.headline.isEmpty ? "（無標題）" : n.headline).foregroundStyle(.white).lineLimit(1)
                                    Text(snippet(n.text)).font(.caption).foregroundStyle(Theme.secondary).lineLimit(2)
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜尋全部")
            .navigationTitle("搜尋")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { dismiss() } } }
            .sheet(item: $openTodo) { TodoDetailSheet(todo: $0) }
            .sheet(item: $openProject) { p in NavigationStack { ProjectDetailView(project: p) }.preferredColorScheme(.dark) }
            .sheet(item: $openNote) { NoteDetailSheet(note: $0) }
            .fullScreenCover(item: $editNote) { NoteEditorView(note: $0) }
        }
        .preferredColorScheme(.dark)
    }

    /// 關鍵字前後各取一段，讓人看得出是哪裡符合。
    private func snippet(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        guard let r = flat.range(of: q, options: .caseInsensitive) else { return String(flat.prefix(60)) }
        let start = flat.index(r.lowerBound, offsetBy: -20, limitedBy: flat.startIndex) ?? flat.startIndex
        let end = flat.index(r.upperBound, offsetBy: 40, limitedBy: flat.endIndex) ?? flat.endIndex
        return (start > flat.startIndex ? "…" : "") + flat[start..<end]
    }
}
