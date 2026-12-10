import SwiftUI

// MARK: - 編輯器的「購物清單模式」

private struct ShoppingListKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// 這則筆記是購物清單（「要買」抽屜，或有任何一行填了價錢）：勾選行右邊顯示價錢。
    var shoppingList: Bool {
        get { self[ShoppingListKey.self] }
        set { self[ShoppingListKey.self] = newValue }
    }
}

/// 勾選行右邊的價錢：「$450 × 2」；沒填價錢顯示虛線圈。
struct PriceTag: View {
    let block: Block
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            if let p = block.price {
                HStack(spacing: 2) {
                    Text(MoneyText.amount(p))
                    if let q = block.qty, q > 1 { Text("× \(q)").foregroundStyle(Theme.secondary) }
                }
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(block.checked ? Theme.tertiary : .white)
            } else {
                Text("$ ?")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.tertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .overlay(Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(Theme.tertiary))
                    .accessibilityLabel("還沒填價錢")
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("block.price")
    }
}

/// 改一行的價錢、數量、分類（數字鍵盤）。
struct PriceEditSheet: View {
    @Binding var block: Block
    var title = "價錢"
    @Environment(\.dismiss) private var dismiss
    @State private var priceText = ""
    @State private var qtyText = ""
    @State private var category: ExpenseCategory?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("單價 $").foregroundStyle(Theme.secondary)
                        TextField("0", text: $priceText)
                            .keyboardType(.numberPad)
                            .font(.title2.weight(.bold))
                            .focused($focused)
                            .accessibilityIdentifier("price.field")
                    }
                    Stepper(value: Binding(get: { Int(qtyText) ?? 1 }, set: { qtyText = "\(max(1, $0))" }), in: 1...999) {
                        Text("數量 \(Int(qtyText) ?? 1)")
                    }
                    if let p = Int(priceText), (Int(qtyText) ?? 1) > 1 {
                        Text("小計 \(MoneyText.amount(p * (Int(qtyText) ?? 1)))").foregroundStyle(Theme.secondary)
                    }
                } header: {
                    Text(block.text.isEmpty ? "這一項" : block.text)
                }
                Section("分類") {
                    Picker("分類", selection: $category) {
                        Text("自動").tag(ExpenseCategory?.none)
                        ForEach(ExpenseCategory.allCases) { c in Text(c.name).tag(ExpenseCategory?.some(c)) }
                    }
                }
                if block.price != nil {
                    Section {
                        Button("清掉價錢", role: .destructive) {
                            block.price = nil
                            block.qty = nil
                            dismiss()
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("好") {
                        let p = Int(priceText.filter(\.isNumber))
                        block.price = (p ?? 0) > 0 ? p : nil
                        let q = Int(qtyText) ?? 1
                        block.qty = q > 1 ? q : nil
                        block.categoryKey = category?.rawValue
                        dismiss()
                    }
                    .bold()
                    .accessibilityIdentifier("price.done")
                }
            }
        }
        .presentationDetents([.medium])
        .preferredColorScheme(.dark)
        .onAppear {
            priceText = block.price.map { "\($0)" } ?? ""
            qtyText = "\(block.qty ?? 1)"
            category = block.categoryKey.flatMap(ExpenseCategory.init(rawValue:))
            focused = true
        }
    }
}

/// 清單筆記上方的合計卡：還要花／已買・花了／預算還剩；分類膠囊篩選；已買的收起來。
struct ListTotalsCard: View {
    let totals: ListTotals
    var budget: Int? = nil
    var budgetSpent: Int = 0
    var categories: [ExpenseCategory]
    @Binding var filter: ExpenseCategory?
    @Binding var showBought: Bool
    var onScan: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("還要花").font(.caption).foregroundStyle(Theme.secondary)
                    Text(MoneyText.amount(totals.remaining))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .accessibilityIdentifier("list.remaining")
                    Text(totals.unpriced > 0 ? "\(totals.remainingCount) 件・\(totals.unpriced) 件還沒填價錢" : "\(totals.remainingCount) 件")
                        .font(.caption2).foregroundStyle(Theme.tertiary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("已買 \(totals.boughtCount) 件・花了").font(.caption).foregroundStyle(Theme.secondary)
                    Text(MoneyText.amount(totals.bought))
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("list.bought")
                }
            }
            if let b = budget, b > 0 {
                let left = b - budgetSpent - totals.remaining
                ProgressView(value: min(1, Double(budgetSpent) / Double(b)))
                    .tint(left < 0 ? .red : .green)
                Text(left >= 0 ? "預算 \(MoneyText.amount(b))・全買完還剩 \(MoneyText.amount(left))" : "全買完會超出預算 \(MoneyText.amount(-left))")
                    .font(.caption).foregroundStyle(left < 0 ? .red : Theme.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if categories.count > 1 {
                        capsule("全部", selected: filter == nil) { filter = nil }
                        ForEach(categories) { c in
                            capsule(c.name, selected: filter == c) { filter = filter == c ? nil : c }
                        }
                    }
                    if totals.boughtCount > 0 {
                        capsule(showBought ? "收起已買" : "顯示已買 \(totals.boughtCount)", selected: false, icon: showBought ? "chevron.up" : "chevron.down") {
                            showBought.toggle()
                        }
                    }
                    capsule("掃收據", selected: false, icon: "doc.text.viewfinder", action: onScan)
                }
            }
        }
        .padding(16)
        .cardStyle(tint: .green)
    }

    private func capsule(_ text: String, selected: Bool, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon) }
                Text(text)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(selected ? .black : .white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(selected ? Color.white : Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
