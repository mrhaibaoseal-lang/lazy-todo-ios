import SwiftUI
import SwiftData
import PhotosUI

/// 一筆支出的草稿（新增或編輯共用）。
struct ExpenseDraft: Identifiable {
    var id = UUID()
    var amount: Int = 0
    var title = ""
    var category: ExpenseCategory = .other
    var date = Date()
    var projectID: UUID? = nil
    var paidBy = "我"
    var splitWith: [String] = []
    var isDeposit = false
    var depositReturned = false
    var receiptPhoto: String? = nil
    var memo = ""
    var kind = "manual"

    init() {}

    init(_ e: Expense) {
        amount = e.amount; title = e.title; category = e.category; date = e.date; projectID = e.projectID
        paidBy = e.paidBy; splitWith = e.splitWith; isDeposit = e.isDeposit; depositReturned = e.depositReturned
        receiptPhoto = e.receiptPhoto; memo = e.memo; kind = e.sourceKind
    }

    func apply(to e: Expense) {
        e.amount = amount; e.title = title.trimmingCharacters(in: .whitespaces); e.categoryKey = category.rawValue
        e.date = date; e.projectID = projectID; e.paidBy = paidBy.isEmpty ? "我" : paidBy; e.splitWith = splitWith
        e.isDeposit = isDeposit; e.depositReturned = depositReturned; e.receiptPhoto = receiptPhoto; e.memo = memo
    }
}

/// 編輯／新增支出：金額、名稱、分類、日期、專案、誰付的、分給誰、收據照片、備註。
struct ExpenseEditSheet: View {
    var expense: Expense? = nil
    var initial = ExpenseDraft()
    var onSaved: (Expense) -> Void = { _ in }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Project.createdAt, order: .reverse) private var projects: [Project]

    @State private var d = ExpenseDraft()
    @State private var amountText = ""
    @State private var loaded = false
    @State private var photoItem: PhotosPickerItem?
    @State private var newMember = ""
    @State private var confirmDelete = false
    @FocusState private var amountFocused: Bool

    private var project: Project? { projects.first { $0.id == d.projectID } }
    private var people: [String] { ["我"] + (project?.members ?? []) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("$").font(.system(size: 34, weight: .bold)).foregroundStyle(Theme.secondary)
                        TextField("0", text: $amountText)
                            .keyboardType(.numberPad)
                            .font(.system(size: 40, weight: .bold, design: .rounded))
                            .focused($amountFocused)
                            .accessibilityIdentifier("expense.amount")
                    }
                    TextField("買了什麼", text: $d.title)
                        .accessibilityIdentifier("expense.title")
                }

                Section("分類") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 10) {
                        ForEach(ExpenseCategory.allCases) { c in
                            Button { d.category = c } label: {
                                VStack(spacing: 4) {
                                    IconView(ref: c.icon, size: 28)
                                    Text(c.name).font(.caption2.weight(.semibold))
                                        .foregroundStyle(d.category == c ? .white : Theme.secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(d.category == c ? DrawerColor.color(for: c.colorKey).opacity(0.35) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section {
                    DatePicker("日期", selection: $d.date, displayedComponents: .date)
                    Picker("專案", selection: $d.projectID) {
                        Text("不掛專案").tag(UUID?.none)
                        ForEach(projects.filter { !$0.finished || $0.id == d.projectID }) { p in
                            Text(p.name).tag(UUID?.some(p.id))
                        }
                    }
                }

                Section {
                    Picker("誰先付的", selection: $d.paidBy) {
                        ForEach(people, id: \.self) { Text($0).tag($0) }
                    }
                    if people.count > 1 {
                        Toggle("要平分", isOn: Binding(
                            get: { !d.splitWith.isEmpty },
                            set: { d.splitWith = $0 ? people : [] }))
                        if !d.splitWith.isEmpty {
                            ForEach(people, id: \.self) { p in
                                Button {
                                    if d.splitWith.contains(p) { d.splitWith.removeAll { $0 == p } } else { d.splitWith.append(p) }
                                } label: {
                                    HStack {
                                        Image(systemName: d.splitWith.contains(p) ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(d.splitWith.contains(p) ? Theme.accent : Theme.secondary)
                                        Text(p).foregroundStyle(.white)
                                        Spacer()
                                        if d.splitWith.contains(p), let a = Int(amountText) {
                                            Text(MoneyText.amount(SplitCalculator.shares(a, among: d.splitWith)[p] ?? 0))
                                                .foregroundStyle(Theme.secondary)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if let p = project {
                        HStack {
                            TextField("加分帳的人（名字）", text: $newMember)
                            Button("加入") {
                                let n = newMember.trimmingCharacters(in: .whitespaces)
                                guard !n.isEmpty, n != "我", !p.members.contains(n) else { return }
                                p.members.append(n)
                                if !d.splitWith.isEmpty { d.splitWith.append(n) }
                                newMember = ""
                            }
                            .disabled(newMember.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                } header: {
                    Text("分帳")
                } footer: {
                    if project == nil { Text("掛到專案後，可以加專案成員一起分帳。") }
                }

                Section {
                    Toggle("這是押金（不算花費）", isOn: $d.isDeposit)
                    if d.isDeposit { Toggle("押金已退回", isOn: $d.depositReturned) }
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(d.receiptPhoto == nil ? "加收據照片" : "換收據照片", systemImage: "doc.text.viewfinder")
                    }
                    if let p = d.receiptPhoto {
                        PhotoView(name: p, thumb: true)
                            .frame(height: 160)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    TextField("備註", text: $d.memo, axis: .vertical)
                }

                if expense != nil {
                    Section {
                        Button("刪除這筆", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(expense == nil ? "記一筆" : "編輯支出")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("存") { save() }
                        .bold()
                        .disabled((Int(amountText) ?? 0) <= 0)
                        .accessibilityIdentifier("expense.save")
                }
            }
            .confirmationDialog("刪除這筆支出？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("刪除", role: .destructive) {
                    guard let e = expense else { return }
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { MoneyOps.deleteFromList(e, in: context) }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            d = expense.map(ExpenseDraft.init) ?? initial
            amountText = d.amount > 0 ? "\(d.amount)" : ""
            if expense == nil && d.amount == 0 { amountFocused = true }
        }
        .onChange(of: amountText) { _, t in
            let digits = t.filter(\.isNumber)
            if digits != t { amountText = digits }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let name = PhotoStore.save(data: data) {
                    d.receiptPhoto = name
                }
                photoItem = nil
            }
        }
    }

    private func save() {
        guard let a = Int(amountText), a > 0 else { return }
        d.amount = a
        if d.title.trimmingCharacters(in: .whitespaces).isEmpty { d.title = d.category.name }
        let e: Expense
        if let x = expense {
            e = x
        } else {
            e = Expense(amount: a, title: d.title)
            e.sourceKind = d.kind
            context.insert(e)
        }
        d.apply(to: e)
        try? context.save()
        onSaved(e)
        dismiss()
    }
}
