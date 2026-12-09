import SwiftUI
import SwiftData

/// 花費頁：月份切換、本月花費＋預算、分類長條、平均一天還能花、三格摘要、依天分組的支出。
struct SpendView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Expense.date, order: .reverse) private var all: [Expense]
    @Query private var projects: [Project]

    @State private var month = Date()
    @State private var editing: Expense?
    @State private var adding = false
    @State private var budgetText = ""
    @State private var editingBudget = false
    @State private var budget = MoneySettings.monthlyBudget
    @State private var filter: ExpenseCategory?
    @State private var csvURL: URL?

    private var cal: Calendar { Calendar.current }

    private var monthItems: [Expense] {
        let (s, e) = SpendStats.monthRange(month)
        return all.filter { !$0.isGone && $0.date >= s && $0.date < e }
    }
    private var spending: [Expense] { monthItems.filter(\.countsAsSpending) }
    private var spent: Int { MoneyOps.spent(monthItems) }
    private var isThisMonth: Bool { cal.isDate(month, equalTo: Date(), toGranularity: .month) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    monthSwitcher
                    totalCard
                    if !spending.isEmpty { categoryCard }
                    summaryRow
                    listSection
                    Color.clear.frame(height: 70)
                }
                .padding(.horizontal, 18)
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle("花費")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { budgetText = budget > 0 ? "\(budget)" : ""; editingBudget = true } label: {
                            Label("每月預算", systemImage: "target")
                        }
                        Button { csvURL = exportCSV() } label: { Label("匯出這個月（CSV）", systemImage: "tablecells") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { adding = true } label: {
                    Label("記一筆", systemImage: "plus")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 26)
                        .frame(height: 50)
                        .glass(Capsule())
                }
                .padding(.bottom, 8)
                .accessibilityIdentifier("spend.add")
            }
            .sheet(item: $editing) { ExpenseEditSheet(expense: $0) }
            .sheet(isPresented: $adding) { ExpenseEditSheet(initial: newDraft()) }
            .sheet(item: $csvURL) { ActivityView(items: [$0]) }
            .alert("每月預算", isPresented: $editingBudget) {
                TextField("例如 12000（0＝不設）", text: $budgetText).keyboardType(.numberPad)
                Button("取消", role: .cancel) {}
                Button("存") {
                    budget = Int(budgetText.filter(\.isNumber)) ?? 0
                    MoneySettings.monthlyBudget = budget
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - 區塊

    private var monthSwitcher: some View {
        HStack {
            Button { month = cal.date(byAdding: .month, value: -1, to: month) ?? month } label: {
                Image(systemName: "chevron.left").frame(width: 36, height: 36).glass(Circle())
            }
            Spacer()
            Text(monthTitle).font(.headline).foregroundStyle(.white)
            Spacer()
            Button { month = cal.date(byAdding: .month, value: 1, to: month) ?? month } label: {
                Image(systemName: "chevron.right").frame(width: 36, height: 36).glass(Circle())
            }
            .disabled(isThisMonth)
            .opacity(isThisMonth ? 0.3 : 1)
        }
        .foregroundStyle(.white)
        .padding(.top, 8)
    }

    private var monthTitle: String {
        let c = cal.dateComponents([.year, .month], from: month)
        return "\(c.year ?? 0) 年 \(c.month ?? 0) 月"
    }

    private var totalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isThisMonth ? "這個月花了" : "這個月共花了").font(.subheadline).foregroundStyle(Theme.secondary)
            Text(MoneyText.amount(spent))
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .accessibilityIdentifier("spend.total")
            if budget > 0 {
                let left = budget - spent
                ProgressView(value: min(1, Double(spent) / Double(budget)))
                    .tint(left < 0 ? .red : (Double(spent) / Double(budget) > 0.8 ? .orange : .green))
                HStack {
                    Text(left >= 0 ? "預算 \(MoneyText.amount(budget))・還剩 \(MoneyText.amount(left))" : "超出預算 \(MoneyText.amount(-left))")
                        .foregroundStyle(left < 0 ? .red : Theme.secondary)
                    Spacer()
                    if isThisMonth, let per = SpendStats.dailyAllowance(budget: budget, spent: spent) {
                        Text("平均一天還可以花 \(MoneyText.amount(per))").foregroundStyle(.white)
                    }
                }
                .font(.footnote)
            } else {
                Button { budgetText = ""; editingBudget = true } label: {
                    Label("設每月預算", systemImage: "target").font(.footnote.weight(.semibold))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(tint: .green)
    }

    private var categoryCard: some View {
        let cats = SpendStats.byCategory(spending.map { e in (e.category, e.amount) })
        let total = max(1, cats.reduce(0) { $0 + $1.amount })
        return VStack(alignment: .leading, spacing: 12) {
            // 彩色長條
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(cats) { c in
                        Rectangle().fill(DrawerColor.color(for: c.category.colorKey))
                            .frame(width: max(3, geo.size.width * CGFloat(c.amount) / CGFloat(total)))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 12)
            ForEach(cats) { c in
                Button { filter = filter == c.category ? nil : c.category } label: {
                    HStack(spacing: 10) {
                        IconView(ref: c.category.icon, size: 24)
                        Text(c.category.name).foregroundStyle(.white)
                        Text("\(c.amount * 100 / total)%").font(.caption).foregroundStyle(Theme.tertiary)
                        Spacer()
                        Text(MoneyText.amount(c.amount)).foregroundStyle(.white).monospacedDigit()
                        if filter == c.category { Image(systemName: "line.3.horizontal.decrease.circle.fill").foregroundStyle(Theme.accent) }
                    }
                    .font(.subheadline)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .cardStyle()
    }

    private var summaryRow: some View {
        let inProjects = spending.filter { $0.projectID != nil }.reduce(0) { $0 + $1.amount }
        return HStack(spacing: 10) {
            summaryCell("掛在專案", MoneyText.amount(inProjects), color: .purple)
            summaryCell("別人欠我", MoneyText.amount(MoneyOps.owedToMe(all.filter { !$0.isGone })), color: .green)
            summaryCell("押金待退", MoneyText.amount(MoneyOps.depositsPending(all.filter { !$0.isGone })), color: .orange)
        }
    }

    private func summaryCell(_ title: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.secondary)
            Text(value).font(.headline).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var days: [(day: Date, items: [Expense])] {
        let items = monthItems.filter { filter == nil || $0.category == filter }
        let groups = Dictionary(grouping: items) { cal.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!.sorted { $0.createdAt > $1.createdAt }) }
    }

    @ViewBuilder
    private var listSection: some View {
        if monthItems.isEmpty {
            VStack(spacing: 8) {
                IconView(ref: IconRef.emoji("money_bag"), size: 56)
                Text("這個月還沒記帳").foregroundStyle(Theme.secondary)
                Text("在今日輸入框打「午餐 120」就會記一筆").font(.caption).foregroundStyle(Theme.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 30)
        } else {
            if let f = filter {
                Button { filter = nil } label: { Label("只看「\(f.name)」・點這裡看全部", systemImage: "xmark.circle") }
                    .font(.footnote)
            }
            // 用 List 才能左滑刪除
            List {
                ForEach(days, id: \.day) { g in
                    Section {
                        ForEach(g.items) { e in
                            ExpenseRow(expense: e, projectName: projects.first { $0.id == e.projectID }?.name)
                                .contentShape(Rectangle())
                                .onTapGesture { editing = e }
                                .listRowBackground(Theme.card)
                                .swipeActions {
                                    Button(role: .destructive) {
                                        let x = e
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MoneyOps.deleteFromList(x, in: context) }
                                    } label: { Label("刪除", systemImage: "trash") }
                                }
                        }
                    } header: {
                        HStack {
                            Text(DateText.relative(g.day) == DateText.md(g.day) ? DateText.mdE(g.day) : DateText.relative(g.day))
                            Spacer()
                            Text(MoneyText.amount(g.items.filter(\.countsAsSpending).reduce(0) { $0 + $1.amount }))
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .frame(height: CGFloat(monthItems.count) * 62 + CGFloat(days.count) * 46 + 20)
            .padding(.horizontal, -18)
        }
    }

    private func newDraft() -> ExpenseDraft {
        var d = ExpenseDraft()
        if !isThisMonth { d.date = SpendStats.monthRange(month).start }
        return d
    }

    private func exportCSV() -> URL? {
        let rows = monthItems.sorted { $0.date < $1.date }.map { e in
            SpendStats.CSVRow(date: e.date, title: e.title, category: e.isDeposit ? "押金" : e.category.name, amount: e.amount,
                              project: projects.first { $0.id == e.projectID }?.name ?? "", paidBy: e.paidBy, memo: e.memo)
        }
        let c = cal.dateComponents([.year, .month], from: month)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("花費-\(c.year ?? 0)-\(c.month ?? 0).csv")
        try? SpendStats.csv(rows).data(using: .utf8)?.write(to: url, options: .atomic)
        return url
    }
}

/// 支出列表的一行。
struct ExpenseRow: View {
    let expense: Expense
    var projectName: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            IconView(ref: expense.category.icon, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(expense.title.isEmpty ? expense.category.name : expense.title)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                HStack(spacing: 6) {
                    Text(expense.isDeposit ? (expense.depositReturned ? "押金・已退" : "押金") : expense.category.name)
                    if let p = projectName { Text("・\(p)") }
                    if expense.isShared { Text("・\(expense.paidBy)付、\(expense.splitWith.count) 人分") }
                    if expense.receiptPhoto != nil { Image(systemName: "doc.text.image") }
                }
                .font(.caption)
                .foregroundStyle(Theme.secondary)
                .lineLimit(1)
            }
            Spacer()
            Text(MoneyText.amount(expense.amount))
                .font(.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(expense.isDeposit ? Theme.secondary : .white)
                .strikethrough(expense.isDeposit && expense.depositReturned)
        }
        .padding(.vertical, 4)
    }
}
