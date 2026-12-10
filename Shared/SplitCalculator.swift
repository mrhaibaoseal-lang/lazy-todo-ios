import Foundation

/// 分帳用的一筆（和 SwiftData 無關，方便測試）。
struct SplitEntry: Equatable {
    var amount: Int
    var paidBy: String
    var splitWith: [String]     // 空＝不分帳
}

/// 誰先墊的錢、每人該收該付、最少轉帳。
enum SplitCalculator {
    struct Transfer: Equatable, Identifiable {
        var from: String
        var to: String
        var amount: Int
        var id: String { "\(from)→\(to)" }
    }

    struct PersonSummary: Equatable, Identifiable {
        var name: String
        var paid: Int        // 墊了多少（只算要分帳的）
        var share: Int       // 自己應該負擔多少
        var balance: Int { paid - share }   // 正＝該收，負＝該付
        var id: String { name }
    }

    /// 把 amount 平分給 people：除不盡的零頭，一人多 1 元，從排序最前面的人開始。
    static func shares(_ amount: Int, among people: [String]) -> [String: Int] {
        let ps = Array(Set(people)).sorted()
        guard !ps.isEmpty else { return [:] }
        let base = amount / ps.count
        let extra = amount - base * ps.count
        var out: [String: Int] = [:]
        for (i, p) in ps.enumerated() { out[p] = base + (i < extra ? 1 : 0) }
        return out
    }

    /// 每個人的墊付與應負擔。只看有分帳（splitWith 不是空的）的支出。
    static func summary(_ entries: [SplitEntry], members: [String] = []) -> [PersonSummary] {
        var paid: [String: Int] = [:]
        var share: [String: Int] = [:]
        for m in members { paid[m] = 0; share[m] = 0 }
        for e in entries where !e.splitWith.isEmpty && e.amount > 0 {
            paid[e.paidBy, default: 0] += e.amount
            share[e.paidBy, default: 0] += 0
            for (p, v) in shares(e.amount, among: e.splitWith) { share[p, default: 0] += v; paid[p, default: 0] += 0 }
        }
        return paid.keys.sorted { a, b in
            if a == "我" { return b != "我" }
            if b == "我" { return false }
            return a < b
        }
        .map { PersonSummary(name: $0, paid: paid[$0] ?? 0, share: share[$0] ?? 0) }
    }

    /// 每個人的淨額：正＝別人該給他，負＝他該給別人。
    static func balances(_ entries: [SplitEntry]) -> [String: Int] {
        var out: [String: Int] = [:]
        for s in summary(entries) { out[s.name] = s.balance }
        return out
    }

    /// 最少轉帳：每次把「最該付的人」配給「最該收的人」（貪婪法）。
    static func settle(_ balances: [String: Int]) -> [Transfer] {
        var creditors = balances.filter { $0.value > 0 }.map { ($0.key, $0.value) }
        var debtors = balances.filter { $0.value < 0 }.map { ($0.key, -$0.value) }
        var out: [Transfer] = []
        func sort() {
            creditors.sort { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
            debtors.sort { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
        }
        sort()
        while let c = creditors.first, let d = debtors.first {
            let x = min(c.1, d.1)
            if x > 0 { out.append(Transfer(from: d.0, to: c.0, amount: x)) }
            creditors[0].1 -= x
            debtors[0].1 -= x
            creditors.removeAll { $0.1 <= 0 }
            debtors.removeAll { $0.1 <= 0 }
            sort()
        }
        return out
    }

    static func settle(_ entries: [SplitEntry]) -> [Transfer] { settle(balances(entries)) }

    /// 給 LINE 的結算文字。
    static func lineText(project: String, categoryTotals: [(String, Int)], total: Int, transfers: [Transfer]) -> String {
        var lines = ["【\(project)】花費結算", "總共 \(MoneyText.amount(total))"]
        if !categoryTotals.isEmpty {
            lines.append("")
            for (name, v) in categoryTotals { lines.append("・\(name) \(MoneyText.amount(v))") }
        }
        lines.append("")
        if transfers.isEmpty {
            lines.append("大家都不用再轉帳 👍")
        } else {
            lines.append("要轉帳：")
            for t in transfers { lines.append("\(t.from) → \(t.to) \(MoneyText.amount(t.amount))") }
        }
        return lines.joined(separator: "\n")
    }
}
