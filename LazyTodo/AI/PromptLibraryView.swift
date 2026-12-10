import SwiftUI
import SwiftData

/// C3 提示詞庫：新增、改、刪、排序。
struct PromptLibraryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \PromptTemplate.sortIndex) private var prompts: [PromptTemplate]
    @State private var editing: PromptTemplate?
    @State private var adding = false

    var body: some View {
        List {
            Section {
                ForEach(prompts) { p in
                    Button { editing = p } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(p.name).foregroundStyle(.primary)
                                Spacer()
                                Text(PromptScope(rawValue: p.scope)?.name ?? "全部").font(.caption).foregroundStyle(.secondary)
                            }
                            Text(p.body.replacingOccurrences(of: "\n", with: " ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }
                .onDelete { idx in
                    for i in idx { context.delete(prompts[i]) }
                    try? context.save()
                }
                .onMove { from, to in
                    var arr = prompts
                    arr.move(fromOffsets: from, toOffset: to)
                    for (i, p) in arr.enumerated() { p.sortIndex = i }
                    try? context.save()
                }
            } footer: {
                Text("內文可以放：{標題} {內容} {專案} {日期} {類型} {拍攝日} {地點} {人數}，交給 AI 時會自動換掉。沒放 {內容} 的話，內容會接在最後面。")
            }
        }
        .navigationTitle("提示詞庫")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = true } label: { Image(systemName: "plus") }.accessibilityIdentifier("prompts.add")
            }
        }
        .sheet(item: $editing) { PromptEditSheet(prompt: $0) }
        .sheet(isPresented: $adding) { PromptEditSheet(prompt: nil) }
        .onAppear { PromptDefaults.seedIfNeeded(context) }
    }
}

struct PromptEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var all: [PromptTemplate]
    let prompt: PromptTemplate?

    @State private var name = ""
    @State private var bodyText = ""
    @State private var scope: PromptScope = .all
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("名稱（例如：整理成課堂筆記）", text: $name).accessibilityIdentifier("prompt.name")
                Picker("用在", selection: $scope) {
                    ForEach(PromptScope.allCases) { Text($0.name).tag($0) }
                }
                Section("內文") {
                    TextEditor(text: $bodyText).frame(minHeight: 200).accessibilityIdentifier("prompt.body")
                }
                Section("插入代入欄位") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(PromptFill.placeholders, id: \.self) { p in
                                Button(p) { bodyText += p }.buttonStyle(.bordered)
                            }
                        }
                    }
                }
            }
            .navigationTitle(prompt == nil ? "新增提示詞" : "編輯提示詞")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("存") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("prompt.save")
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                name = prompt?.name ?? ""
                bodyText = prompt?.body ?? ""
                scope = PromptScope(rawValue: prompt?.scope ?? "all") ?? .all
            }
        }
    }

    private func save() {
        let p = prompt ?? {
            let n = PromptTemplate(name: "", body: "", sortIndex: (all.map(\.sortIndex).max() ?? -1) + 1)
            context.insert(n)
            return n
        }()
        p.name = name.trimmingCharacters(in: .whitespaces)
        p.body = bodyText
        p.scope = scope.rawValue
        try? context.save()
        dismiss()
    }
}
