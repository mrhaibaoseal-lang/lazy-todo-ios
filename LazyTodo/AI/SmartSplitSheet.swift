import SwiftUI
import SwiftData

/// B1 確認卡（底部半張）：AI 把一句話拆成幾件，每件可勾掉、點一下改，再「全部存起來」。
struct SmartSplitSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Expense.date, order: .reverse) private var expenses: [Expense]

    let original: String
    @State var drafts: [SplitDraft]
    /// 存完（回傳結果文字）；按「當一則筆記存」時回傳 nil，由呼叫端照舊存。
    var onDone: (String?) -> Void

    @State private var editing: UUID?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("「\(original)」")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(3)
                        .listRowBackground(Color.clear)
                }
                Section {
                    ForEach($drafts) { $d in row($d) }
                } header: {
                    Label("AI 看出 \(drafts.count) 件事", systemImage: "sparkles")
                } footer: {
                    if let left = monthLeft {
                        Text(left >= 0 ? "記完這個月還剩 \(MoneyText.amount(left))" : "記完這個月超出 \(MoneyText.amount(-left))")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("要存這些嗎？")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("當一則筆記") {
                        dismiss()
                        onDone(nil)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    let s = SmartSplit.save(drafts, in: context)
                    WidgetSync.refresh(context)
                    dismiss()
                    onDone(SmartSplit.summary(s))
                } label: {
                    Text(chosenCount == drafts.count ? "全部存起來" : "存 \(chosenCount) 件")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(chosenCount == 0 ? Color.gray.opacity(0.4) : Color.orange, in: Capsule())
                        .foregroundStyle(.white)
                }
                .disabled(chosenCount == 0)
                .padding(.horizontal, 18)
                .padding(.bottom, 8)
                .accessibilityIdentifier("split.saveAll")
            }
        }
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private var chosenCount: Int { drafts.filter(\.include).count }

    /// 本月預算剩多少（有勾花費、也有設預算才顯示）。
    private var monthLeft: Int? {
        let budget = MoneySettings.monthlyBudget
        let adding = drafts.filter { $0.include && $0.kind == .expense }.compactMap(\.amount).reduce(0, +)
        guard budget > 0, adding > 0 else { return nil }
        let range = SpendStats.monthRange(Date())
        let spent = MoneyOps.spent(expenses.filter { !$0.isGone && $0.date >= range.start && $0.date < range.end })
        return budget - spent - adding
    }

    private func row(_ d: Binding<SplitDraft>) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button { d.wrappedValue.include.toggle() } label: {
                Image(systemName: d.wrappedValue.include ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(d.wrappedValue.include ? Color.orange : Theme.tertiary)
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 4) {
                if editing == d.wrappedValue.id {
                    TextField("標題", text: d.title, axis: .vertical)
                        .onSubmit { editing = nil }
                    if d.wrappedValue.kind == .expense {
                        TextField("金額", value: Binding(get: { d.wrappedValue.amount ?? 0 }, set: { d.wrappedValue.amount = $0 }), format: .number)
                            .keyboardType(.numberPad)
                    }
                    if d.wrappedValue.kind != .note {
                        DatePicker("日期", selection: Binding(get: { d.wrappedValue.date ?? Date() }, set: { d.wrappedValue.date = $0 }),
                                   displayedComponents: d.wrappedValue.hasTime ? [.date, .hourAndMinute] : [.date])
                            .font(.footnote)
                    }
                } else {
                    Text(d.wrappedValue.title)
                        .foregroundStyle(d.wrappedValue.include ? .white : Theme.tertiary)
                        .strikethrough(!d.wrappedValue.include)
                        .lineLimit(3)
                        .onTapGesture { editing = d.wrappedValue.id }
                }
                HStack(spacing: 6) {
                    Menu {
                        ForEach(AIInputItem.Kind.allCases, id: \.self) { k in
                            Button(SplitDraft(kind: k, title: "").kindName) { d.wrappedValue.kind = k }
                        }
                    } label: {
                        Label(d.wrappedValue.kindName, systemImage: d.wrappedValue.kindIcon)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                    Text(detail(d.wrappedValue)).font(.caption).foregroundStyle(Theme.secondary)
                }
            }
            Spacer(minLength: 0)
            if editing == d.wrappedValue.id {
                Button("好") { editing = nil }.font(.footnote.weight(.bold))
            }
        }
        .padding(.vertical, 2)
    }

    private func detail(_ d: SplitDraft) -> String {
        var parts: [String] = []
        switch d.kind {
        case .expense:
            if let a = d.amount { parts.append(MoneyText.amount(a)) }
            parts.append(d.category.name)
            if let day = d.date, !Calendar.current.isDateInToday(day) { parts.append(DateText.relative(day)) }
        case .todo, .reminder:
            if let day = d.date {
                parts.append(DateText.relative(day) + (d.hasTime ? " " + DateText.time(day) : ""))
            } else {
                parts.append("沒有日期")
            }
            if d.rule.isRepeating { parts.append("重複") }
            if let l = d.listName { parts.append("#" + l) }
            if d.flagged { parts.append("重要") }
        case .note:
            parts.append("存進筆記牆")
        }
        return parts.joined(separator: "・")
    }
}
