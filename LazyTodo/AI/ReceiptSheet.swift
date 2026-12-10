import SwiftUI
import SwiftData

/// B4 確認頁：金額大字、店家、類別、日期、收據照片、「順便打勾」的清單行。
struct ReceiptSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Project.createdAt, order: .reverse) private var projects: [Project]

    let photo: String?
    let guess: ReceiptGuess
    let matches: [ListMatch]
    var projectID: UUID? = nil
    /// 存好了：支出＋要打勾的清單行
    var onSaved: (Expense, Set<UUID>) -> Void

    @State private var amount = 0
    @State private var title = ""
    @State private var category: ExpenseCategory = .other
    @State private var date = Date()
    @State private var tick: Set<UUID> = []
    @State private var project: UUID?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 6) {
                        TextField("0", value: $amount, format: .number)
                            .keyboardType(.numberPad)
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("receipt.amount")
                        Text(guess.byAI ? "AI 從收據讀出來的，請確認" : (guess.total == nil ? "沒讀到金額，請自己填" : "從收據文字抓的，請確認"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                Section {
                    TextField("店家／名稱", text: $title)
                    Picker("類別", selection: $category) {
                        ForEach(ExpenseCategory.allCases) { c in Text(c.name).tag(c) }
                    }
                    DatePicker("日期", selection: $date, displayedComponents: .date)
                    if !projects.filter({ !$0.finished }).isEmpty {
                        Picker("專案", selection: $project) {
                            Text("不放").tag(UUID?.none)
                            ForEach(projects.filter { !$0.finished }) { p in Text(p.name).tag(UUID?.some(p.id)) }
                        }
                    }
                }
                if !guess.items.isEmpty {
                    Section("品項") {
                        Text(guess.items.prefix(15).joined(separator: "、")).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if !matches.isEmpty {
                    Section {
                        ForEach(matches) { m in
                            Toggle(isOn: Binding(get: { tick.contains(m.blockID) }, set: { on in
                                if on { tick.insert(m.blockID) } else { tick.remove(m.blockID) }
                            })) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(m.text)
                                    Text("收據上有「\(m.item)」").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .tint(.orange)
                        }
                    } header: {
                        Text("順便打勾（要買清單）")
                    }
                }
                if let p = photo, let img = PhotoStore.load(p, thumb: true) {
                    Section("收據照片") {
                        Image(uiImage: img).resizable().scaledToFit().frame(maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
            .navigationTitle("記一筆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("記下來") { save() }
                        .fontWeight(.bold)
                        .disabled(amount <= 0)
                        .accessibilityIdentifier("receipt.save")
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                amount = guess.total ?? 0
                title = guess.store
                category = guess.category
                date = guess.date ?? Date()
                tick = Set(matches.map(\.blockID))
                project = projectID
            }
        }
        .preferredColorScheme(.dark)
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespaces)
        let e = MoneyOps.add(amount: amount, title: name.isEmpty ? category.name : name, category: category, date: date,
                             projectID: project, kind: "receipt", in: context)
        e.receiptPhoto = photo
        try? context.save()
        onSaved(e, tick)
        dismiss()
    }
}

/// 收據流程的狀態（今日頁、清單編輯器共用）。
struct ReceiptCard: Identifiable {
    let id = UUID()
    var photo: String?
    var guess: ReceiptGuess
    var matches: [ListMatch]
    var projectID: UUID?
}
