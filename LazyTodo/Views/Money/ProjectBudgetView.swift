import SwiftUI
import SwiftData

/// 專案頁上的預算小卡（沒設預算也沒支出就顯示「設預算」）。
struct ProjectBudgetCard: View {
    let project: Project
    @Query(sort: \Expense.date, order: .reverse) private var all: [Expense]

    var body: some View {
        let items = all.filter { !$0.isGone && $0.projectID == project.id }
        let spent = MoneyOps.spent(items)
        NavigationLink {
            ProjectBudgetView(project: project)
        } label: {
            HStack(spacing: 12) {
                IconView(ref: IconRef.emoji("money_bag"), size: 32)
                VStack(alignment: .leading, spacing: 3) {
                    if let b = project.budget, b > 0 {
                        Text("預算 \(MoneyText.amount(b))・已花 \(MoneyText.amount(spent))")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Text(b - spent >= 0 ? "還剩 \(MoneyText.amount(b - spent))" : "超出 \(MoneyText.amount(spent - b))")
                            .font(.caption).foregroundStyle(b - spent >= 0 ? Theme.secondary : .red)
                    } else if spent > 0 {
                        Text("已花 \(MoneyText.amount(spent))").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Text("設預算、看誰先墊的錢").font(.caption).foregroundStyle(Theme.secondary)
                    } else {
                        Text("設預算").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Text("記這個專案花的錢、分帳").font(.caption).foregroundStyle(Theme.secondary)
                    }
                }
                Spacer()
                if let b = project.budget, b > 0 {
                    ProgressView(value: min(1, Double(spent) / Double(b)))
                        .tint(spent > b ? .red : .green)
                        .frame(width: 56)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.tertiary)
            }
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("project.budget")
    }
}

/// 專案預算頁：進度環、已花／預算、還剩、還沒買的估計、分類格、成員、誰先墊的錢、最少轉帳、LINE 結算、CSV。
struct ProjectBudgetView: View {
    @Bindable var project: Project
    @Environment(\.modelContext) private var context
    @Query(sort: \Expense.date, order: .reverse) private var all: [Expense]

    @State private var editingBudget = false
    @State private var budgetText = ""
    @State private var newMember = ""
    @State private var addingMember = false
    @State private var editing: Expense?
    @State private var adding = false
    @State private var category: ExpenseCategory?
    @State private var csvURL: URL?

    private var items: [Expense] { all.filter { !$0.isGone && $0.projectID == project.id } }
    private var spending: [Expense] { items.filter(\.countsAsSpending) }
    private var spent: Int { MoneyOps.spent(items) }

    /// 專案筆記裡還沒勾的清單價錢（還沒買的估計）。
    private var unbought: Int {
        project.notes.filter { !$0.isGone && $0.hasBlocks }
            .flatMap { $0.blocks.flattened }
            .filter { $0.type == .todo && !$0.checked }
            .compactMap(\.lineTotal)
            .reduce(0, +)
    }

    private var summary: [SplitCalculator.PersonSummary] {
        SplitCalculator.summary(spending.filter(\.isShared).map(\.splitEntry), members: project.members.isEmpty ? [] : ["我"] + project.members)
    }

    private var transfers: [SplitCalculator.Transfer] {
        SplitCalculator.settle(spending.filter(\.isShared).map(\.splitEntry))
    }

    private var lineText: String {
        let cats = SpendStats.byCategory(spending.map { e in (e.category, e.amount) }).map { ($0.category.name, $0.amount) }
        return SplitCalculator.lineText(project: project.name, categoryTotals: cats, total: spent, transfers: transfers)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ringCard
                categoryGrid
                membersCard
                if !summary.isEmpty { payersCard }
                expenseList
                Color.clear.frame(height: 70)
            }
            .padding(.horizontal, 18)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("\(project.name)・預算")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: lineText) { Text("LINE 結算").font(.subheadline.weight(.semibold)) }
                    .accessibilityIdentifier("budget.line")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { budgetText = project.budget.map { "\($0)" } ?? ""; editingBudget = true } label: {
                        Label("設預算", systemImage: "target")
                    }
                    Button { csvURL = exportCSV() } label: { Label("匯出支出（CSV，給老師報帳）", systemImage: "tablecells") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button { adding = true } label: {
                Label("記一筆", systemImage: "plus")
                    .font(.headline).foregroundStyle(.white)
                    .padding(.horizontal, 26).frame(height: 50)
                    .glass(Capsule())
            }
            .padding(.bottom, 8)
        }
        .sheet(item: $editing) { ExpenseEditSheet(expense: $0) }
        .sheet(isPresented: $adding) { ExpenseEditSheet(initial: newDraft()) }
        .sheet(item: $csvURL) { ActivityView(items: [$0]) }
        .sheet(item: $category) { c in
            NavigationStack { CategoryDetail(project: project, category: c, items: spending.filter { $0.category == c }) }
                .preferredColorScheme(.dark)
        }
        .alert("專案預算", isPresented: $editingBudget) {
            TextField("例如 15000（0＝不設）", text: $budgetText).keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("存") {
                let v = Int(budgetText.filter(\.isNumber)) ?? 0
                project.budget = v > 0 ? v : nil
                try? context.save()
            }
        }
        .alert("加分帳的人", isPresented: $addingMember) {
            TextField("名字", text: $newMember)
            Button("取消", role: .cancel) { newMember = "" }
            Button("加入") {
                let n = newMember.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty, n != "我", !project.members.contains(n) { project.members.append(n); try? context.save() }
                newMember = ""
            }
        }
    }

    private func newDraft() -> ExpenseDraft {
        var d = ExpenseDraft()
        d.projectID = project.id
        d.category = project.kind == .film ? .props : .other
        if !project.members.isEmpty { d.splitWith = ["我"] + project.members }
        return d
    }

    // MARK: 區塊

    private var ringCard: some View {
        let budget = project.budget ?? 0
        let ratio = budget > 0 ? Double(spent) / Double(budget) : 0
        return HStack(spacing: 18) {
            ZStack {
                Circle().stroke(Theme.card2, lineWidth: 10)
                Circle().trim(from: 0, to: min(1, ratio))
                    .stroke(ratio > 1 ? Color.red : (ratio > 0.8 ? .orange : .green), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(budget > 0 ? "\(Int(ratio * 100))%" : "—").font(.headline.weight(.bold))
            }
            .frame(width: 92, height: 92)
            VStack(alignment: .leading, spacing: 6) {
                Text("已花 \(MoneyText.amount(spent))").font(.title3.weight(.bold)).foregroundStyle(.white)
                    .accessibilityIdentifier("budget.spent")
                if budget > 0 {
                    Text("預算 \(MoneyText.amount(budget))").font(.subheadline).foregroundStyle(Theme.secondary)
                    Text(budget - spent >= 0 ? "還剩 \(MoneyText.amount(budget - spent))" : "超出 \(MoneyText.amount(spent - budget))")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(budget - spent >= 0 ? .green : .red)
                } else {
                    Button { budgetText = ""; editingBudget = true } label: { Label("設預算", systemImage: "target") }
                        .font(.subheadline.weight(.semibold))
                }
                if unbought > 0 {
                    Text("還沒買的估計 \(MoneyText.amount(unbought))").font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .cardStyle(tint: .green)
    }

    private var categoryGrid: some View {
        let sums = SpendStats.byCategory(spending.map { e in (e.category, e.amount) })
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(ExpenseCategory.allCases) { c in
                let v = sums.first { $0.category == c }?.amount ?? 0
                Button { category = c } label: {
                    HStack(spacing: 8) {
                        IconView(ref: c.icon, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name).font(.caption).foregroundStyle(Theme.secondary)
                            Text(MoneyText.amount(v)).font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(v > 0 ? .white : Theme.tertiary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background(DrawerColor.color(for: c.colorKey).opacity(v > 0 ? 0.18 : 0.06),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var membersCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("分帳的人").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                Spacer()
                Button { addingMember = true } label: { Label("加人", systemImage: "person.badge.plus") }
                    .font(.footnote.weight(.semibold))
                    .accessibilityIdentifier("budget.addMember")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    memberChip("我", removable: false)
                    ForEach(project.members, id: \.self) { memberChip($0, removable: true) }
                }
            }
            if project.members.isEmpty {
                Text("加了人之後，記一筆時可以選誰先付、平分給誰。").font(.caption).foregroundStyle(Theme.tertiary)
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func memberChip(_ name: String, removable: Bool) -> some View {
        HStack(spacing: 4) {
            Text(name)
            if removable {
                Button {
                    project.members.removeAll { $0 == name }
                    try? context.save()
                } label: { Image(systemName: "xmark").font(.caption2.weight(.bold)) }
                .buttonStyle(.plain)
            }
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Color.white.opacity(0.12), in: Capsule())
    }

    private var payersCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("誰先墊的錢").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            ForEach(summary) { s in
                HStack {
                    Text(s.name).foregroundStyle(.white)
                    Text("墊了 \(MoneyText.amount(s.paid))").font(.caption).foregroundStyle(Theme.secondary)
                    Spacer()
                    if s.balance > 0 {
                        Text("該收 \(MoneyText.amount(s.balance))").foregroundStyle(.green)
                    } else if s.balance < 0 {
                        Text("該付 \(MoneyText.amount(-s.balance))").foregroundStyle(.orange)
                    } else {
                        Text("剛好").foregroundStyle(Theme.tertiary)
                    }
                }
                .font(.subheadline)
            }
            Divider().overlay(Color.white.opacity(0.15))
            Text("最少轉帳").font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
            if transfers.isEmpty {
                Text("大家都不用再轉帳").font(.footnote).foregroundStyle(Theme.tertiary)
            } else {
                ForEach(transfers) { t in
                    HStack {
                        Text(t.from)
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(Theme.secondary)
                        Text(t.to)
                        Spacer()
                        Text(MoneyText.amount(t.amount)).monospacedDigit()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                }
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityIdentifier("budget.payers")
    }

    @ViewBuilder
    private var expenseList: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("支出（\(items.count) 筆）").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                ForEach(items) { e in
                    Button { editing = e } label: { ExpenseRow(expense: e) }
                        .buttonStyle(.plain)
                    Divider().overlay(Color.white.opacity(0.08))
                }
            }
            .padding(16)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func exportCSV() -> URL? {
        let rows = items.sorted { $0.date < $1.date }.map { e in
            SpendStats.CSVRow(date: e.date, title: e.title, category: e.isDeposit ? "押金" : e.category.name, amount: e.amount,
                              project: project.name, paidBy: e.paidBy, memo: e.memo)
        }
        let safe = project.name.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe)-支出.csv")
        try? SpendStats.csv(rows).data(using: .utf8)?.write(to: url, options: .atomic)
        return url
    }
}

/// 點分類格：列出該類支出；「器材租借」另外列出器材單上借／租的那幾件。
private struct CategoryDetail: View {
    let project: Project
    let category: ExpenseCategory
    let items: [Expense]
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Expense?

    private var gearLines: [Block] {
        guard category == .gearRent else { return [] }
        return project.notes.filter { !$0.isGone && $0.hasBlocks }
            .flatMap { $0.blocks.gearLines }
            .filter { ($0.gear ?? GearInfo()).isBorrowedOrRented }
    }

    var body: some View {
        List {
            if !gearLines.isEmpty {
                Section("器材單上借／租的") {
                    ForEach(gearLines) { b in
                        let g = b.gear ?? GearInfo()
                        HStack {
                            Text(b.text.isEmpty ? "器材" : b.text).foregroundStyle(.white)
                            Text(GearInfo.ownershipName(g.ownership) + (g.lender.isEmpty ? "" : "・\(g.lender)"))
                                .font(.caption).foregroundStyle(Theme.secondary)
                            Spacer()
                            if g.rentTotal > 0 { Text(MoneyText.amount(g.rentTotal)).foregroundStyle(.white) }
                            if g.returned { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        }
                    }
                }
            }
            Section("支出") {
                if items.isEmpty {
                    Text("還沒有").foregroundStyle(Theme.secondary)
                }
                ForEach(items) { e in
                    ExpenseRow(expense: e)
                        .contentShape(Rectangle())
                        .onTapGesture { editing = e }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(category.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
        .sheet(item: $editing) { ExpenseEditSheet(expense: $0) }
    }
}
