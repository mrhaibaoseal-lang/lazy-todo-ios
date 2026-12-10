import Foundation
import SwiftData

/// 錢相關的資料操作：建／改／刪支出，並保持清單、器材單上的連結一致。
@MainActor
enum MoneyOps {
    static func expense(_ id: UUID?, in ctx: ModelContext) -> Expense? {
        guard let id else { return nil }
        return (try? ctx.fetch(FetchDescriptor<Expense>(predicate: #Predicate { $0.id == id })))?.first
    }

    static func expenses(_ ids: [UUID], in ctx: ModelContext) -> [Expense] {
        guard !ids.isEmpty else { return [] }
        let set = Set(ids)
        return ((try? ctx.fetch(FetchDescriptor<Expense>())) ?? []).filter { set.contains($0.id) }
    }

    @discardableResult
    static func add(amount: Int, title: String, category: ExpenseCategory, date: Date = Date(),
                    projectID: UUID? = nil, kind: String = "manual", noteID: UUID? = nil, blockID: UUID? = nil,
                    in ctx: ModelContext) -> Expense {
        let e = Expense(amount: amount, title: title, categoryKey: category.rawValue, date: date)
        e.projectID = projectID
        e.sourceKind = kind
        e.sourceNoteID = noteID
        e.sourceBlockID = blockID
        ctx.insert(e)
        try? ctx.save()
        return e
    }

    /// 清單那行勾掉＝買了：建一筆支出（分類、專案從清單帶過去）。
    static func recordPurchase(_ b: Block, note: Note, in ctx: ModelContext) -> Expense? {
        guard let total = b.lineTotal else { return nil }
        let title = b.text.trimmingCharacters(in: .whitespaces).isEmpty ? "清單項目" : b.text
        let cat = b.categoryKey.flatMap(ExpenseCategory.init(rawValue:)) ?? ExpenseCategory.guess(title) ?? defaultCategory(note)
        return add(amount: total, title: title, category: cat, projectID: note.project?.id, kind: "list",
                   noteID: note.id, blockID: b.id, in: ctx)
    }

    static func defaultCategory(_ note: Note?) -> ExpenseCategory {
        if note?.project?.kind == .film { return .props }
        return .living
    }

    static func delete(_ id: UUID?, in ctx: ModelContext) {
        guard let e = expense(id, in: ctx) else { return }
        ctx.delete(e)
        try? ctx.save()
    }

    /// 從花費頁刪一筆：連到它的清單行／器材行也把連結拿掉（不然再勾一次不會重記）。
    static func deleteFromList(_ e: Expense, in ctx: ModelContext) {
        let eid = e.id
        if let nid = e.sourceNoteID,
           let note = (try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == nid })))?.first,
           note.hasBlocks {
            var bs = note.blocks
            var changed = false
            for b in bs.flattened {
                if b.expenseID == eid { bs.mutate(b.id) { $0.expenseID = nil }; changed = true }
                if b.gear?.expenseID == eid { bs.mutate(b.id) { $0.gear?.expenseID = nil }; changed = true }
                if b.gear?.depositExpenseID == eid { bs.mutate(b.id) { $0.gear?.depositExpenseID = nil }; changed = true }
            }
            if changed { note.blocks = bs }
        }
        ctx.delete(e)
        try? ctx.save()
    }

    // MARK: - 統計

    static func month(_ d: Date, in ctx: ModelContext) -> [Expense] {
        let (start, end) = SpendStats.monthRange(d)
        let desc = FetchDescriptor<Expense>(predicate: #Predicate { $0.date >= start && $0.date < end },
                                            sortBy: [SortDescriptor(\.date, order: .reverse)])
        return (try? ctx.fetch(desc)) ?? []
    }

    static func spent(_ list: [Expense]) -> Int { list.filter(\.countsAsSpending).reduce(0) { $0 + $1.amount } }

    /// 「別人欠我」：所有有分帳的支出裡，我的淨額（正的才算）。
    static func owedToMe(_ all: [Expense]) -> Int {
        max(0, SplitCalculator.balances(all.filter { $0.isShared && $0.countsAsSpending }.map(\.splitEntry))["我"] ?? 0)
    }

    static func depositsPending(_ all: [Expense]) -> Int {
        all.filter { $0.isDeposit && !$0.depositReturned }.reduce(0) { $0 + $1.amount }
    }
}
