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
    @State private var aiTerms: [String] = []
    @State private var aiQuery = ""
    @State private var aiLoading = false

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

    /// B7「可能也是」：AI 把查詢擴充成相關詞，再用一樣的搜尋找（不重複列出關鍵字已找到的）。
    private var aiNoteHits: [Note] {
        guard aiQuery == q, !aiTerms.isEmpty else { return [] }
        let seen = Set(noteHits.map(\.id))
        return notes.filter { n in
            !seen.contains(n.id) && aiTerms.contains { t in
                n.text.localizedCaseInsensitiveContains(t) || (n.linkTitle ?? "").localizedCaseInsensitiveContains(t)
            }
        }
    }

    private var aiTodoHits: [TodoItem] {
        guard aiQuery == q, !aiTerms.isEmpty else { return [] }
        let seen = Set(todoHits.map(\.id))
        return todos.filter { t in !seen.contains(t.id) && aiTerms.contains { t.title.localizedCaseInsensitiveContains($0) } }
    }

    var body: some View {
        NavigationStack {
            List {
                if q.isEmpty {
                    Text("輸入關鍵字，一次找待辦、專案、筆記（PDF 裡的字也找得到）")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                } else if todoHits.isEmpty && projectHits.isEmpty && noteHits.isEmpty && aiNoteHits.isEmpty && aiTodoHits.isEmpty {
                    Text(aiLoading ? "找不到「\(q)」，AI 正在想相關的詞…" : "找不到「\(q)」").foregroundStyle(Theme.secondary)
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
                if !aiNoteHits.isEmpty || !aiTodoHits.isEmpty {
                    Section {
                        ForEach(aiTodoHits.prefix(15)) { t in
                            Button { openTodo = t } label: {
                                Label(t.title, systemImage: t.isDone ? "checkmark.circle.fill" : "circle").foregroundStyle(.white)
                            }
                        }
                        ForEach(aiNoteHits.prefix(30)) { n in
                            Button {
                                if n.kindRaw == "url" || n.kindRaw == "pdf" { openNote = n } else { editNote = n }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(n.headline.isEmpty ? "（無標題）" : n.headline).foregroundStyle(.white).lineLimit(1)
                                    Text(String(n.text.replacingOccurrences(of: "\n", with: " ").prefix(60))).font(.caption).foregroundStyle(Theme.secondary).lineLimit(2)
                                }
                            }
                        }
                    } header: {
                        Label("可能也是・AI 找到", systemImage: "sparkles")
                    } footer: {
                        Text("用這些詞找：" + aiTerms.joined(separator: "、"))
                    }
                    .accessibilityIdentifier("search.aiSection")
                }
            }
            .task(id: q) { await expand(q) }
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

    private func expand(_ query: String) async {
        aiTerms = []
        aiQuery = ""
        guard query.count >= 2, let engine = LocalAI.engine(for: .semanticSearch) else { return }
        // 打字停 0.7 秒才問
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard !Task.isCancelled else { return }
        aiLoading = true
        defer { aiLoading = false }
        let terms = (try? await engine.expandQuery(query)) ?? []
        guard !Task.isCancelled, query == q else { return }
        var seen = Set<String>()
        aiTerms = terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.count <= 20 && $0.lowercased() != query.lowercased() && seen.insert($0.lowercased()).inserted }
            .prefix(8).map { $0 }
        aiQuery = query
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
