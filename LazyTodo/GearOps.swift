import Foundation
import SwiftData

/// 器材單（`.gear` 區塊）和支出、待辦、器材庫之間的連動。
@MainActor
enum GearOps {
    /// 器材單有變動時呼叫：租金→「器材租借」支出、押金→押金支出、借／租的歸還日→待辦。
    /// 依現在的狀態補齊或更新（重複呼叫不會重複建立）。回傳改過連結的區塊。
    static func sync(old: [Block], new: [Block], note: Note, in ctx: ModelContext) -> [Block] {
        let oldGear = old.flattened.filter { $0.type == .gear }
        let newGear = new.flattened.filter { $0.type == .gear }
        guard oldGear != newGear else { return new }
        var out = new
        let projectID = note.project?.id

        // 刪掉的器材行：還沒完成的歸還待辦一起拿掉（錢已經花了，支出留著）
        let alive = Set(newGear.map(\.id))
        for b in oldGear where !alive.contains(b.id) {
            if let tid = b.gear?.todoID, let t = todo(tid, in: ctx), !t.isDone { ctx.delete(t) }
        }

        for b in newGear {
            let before = oldGear.first { $0.id == b.id }
            guard before != b else { continue }
            var g = b.gear ?? GearInfo()
            let name = b.text.trimmingCharacters(in: .whitespaces).isEmpty ? "器材" : b.text.trimmingCharacters(in: .whitespaces)

            // 租金
            let rent = g.rentTotal
            if rent > 0 {
                if let e = MoneyOps.expense(g.expenseID, in: ctx) {
                    if e.amount != rent { e.amount = rent }
                    let t = "租 \(name)"
                    if e.title != t { e.title = t }
                } else {
                    let e = MoneyOps.add(amount: rent, title: "租 \(name)", category: .gearRent, projectID: projectID,
                                         kind: "gear", noteID: note.id, blockID: b.id, in: ctx)
                    e.memo = g.lender.isEmpty ? "" : "向 \(g.lender) 租"
                    g.expenseID = e.id
                }
            } else if g.expenseID != nil {
                MoneyOps.delete(g.expenseID, in: ctx)
                g.expenseID = nil
            }

            // 押金（不算花費；歸還後標成已退回）
            let deposit = g.isBorrowedOrRented ? g.deposit : 0
            if deposit > 0 {
                if let e = MoneyOps.expense(g.depositExpenseID, in: ctx) {
                    if e.amount != deposit { e.amount = deposit }
                    if e.depositReturned != g.returned { e.depositReturned = g.returned }
                } else {
                    let e = MoneyOps.add(amount: deposit, title: "押金 \(name)", category: .gearRent, projectID: projectID,
                                         kind: "gear", noteID: note.id, blockID: b.id, in: ctx)
                    e.isDeposit = true
                    e.depositReturned = g.returned
                    e.memo = g.lender
                    g.depositExpenseID = e.id
                }
            } else if g.depositExpenseID != nil {
                MoneyOps.delete(g.depositExpenseID, in: ctx)
                g.depositExpenseID = nil
            }

            // 歸還日 → 待辦（帶提醒），歸還後自動完成
            if g.isBorrowedOrRented, let rd = g.returnDate {
                let title = "歸還 \(name)" + (g.lender.isEmpty ? "" : "（\(g.lender)）")
                if let t = todo(g.todoID, in: ctx) {
                    if t.title != title { t.title = title }
                    if t.dueDate != rd { t.dueDate = rd }
                    if t.isDone != g.returned {
                        t.isDone = g.returned
                        t.doneAt = g.returned ? Date() : nil
                    }
                } else {
                    let t = TodoItem(title: title, dueDate: rd, hasTime: false)
                    t.sourceNoteID = note.id
                    t.projectID = projectID
                    t.isDone = g.returned
                    ctx.insert(t)
                    g.todoID = t.id
                }
            } else if let t = todo(g.todoID, in: ctx) {
                if !t.isDone { ctx.delete(t) }
                g.todoID = nil
            } else {
                g.todoID = nil
            }

            if g != b.gear { out.mutate(b.id) { $0.gear = g } }
        }
        try? ctx.save()
        return out
    }

    static func todo(_ id: UUID?, in ctx: ModelContext) -> TodoItem? {
        guard let id else { return nil }
        return (try? ctx.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.id == id })))?.first
    }

    /// 器材庫的一件 → 器材單的一行。
    static func block(from item: GearItem) -> Block {
        var b = Block(.gear, text: item.name)
        var g = GearInfo()
        g.itemID = item.id
        g.group = item.group
        g.ownership = item.owned ? "own" : item.defaultOwnership
        g.lender = item.defaultLender
        g.rentPerDay = item.rentPerDay
        g.deposit = item.deposit
        b.gear = g
        return b
    }

    /// 器材單上的一行存進器材庫。
    @discardableResult
    static func saveToLibrary(_ b: Block, in ctx: ModelContext) -> GearItem {
        let g = b.gear ?? GearInfo()
        let grp = g.resolvedGroup(b.text)
        let item = GearItem(name: b.text, group: grp, icon: GearGroup.icon(grp))
        item.owned = g.ownership == "own"
        item.defaultOwnership = g.ownership == "buy" ? "own" : g.ownership
        item.defaultLender = g.lender
        item.rentPerDay = g.rentPerDay
        item.deposit = g.deposit
        let count = (try? ctx.fetchCount(FetchDescriptor<GearItem>())) ?? 0
        item.sortIndex = count
        ctx.insert(item)
        try? ctx.save()
        return item
    }

    /// 器材單缺的東西（要買）→ 加到「要買」抽屜的清單（沒有就建一則「要買的器材」）。
    static func addToShopping(_ name: String, price: Int? = nil, in ctx: ModelContext) -> Note {
        let drawers = (try? ctx.fetch(FetchDescriptor<Drawer>())) ?? []
        let buy = drawers.first { $0.name == "要買" }
        let all = (try? ctx.fetch(FetchDescriptor<Note>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))) ?? []
        let target = all.first { $0.drawer?.id == buy?.id && buy != nil && $0.headline == "要買的器材" && !$0.archived }
        let note: Note
        if let t = target {
            note = t
        } else {
            note = Note(text: "要買的器材")
            note.drawer = buy
            note.iconName = IconRef.emoji("shopping_bags")
            note.blocks = []
            ctx.insert(note)
        }
        var bs = note.blocks
        var line = Block(.todo, text: name)
        line.price = price
        line.categoryKey = ExpenseCategory.props.rawValue
        if !bs.contains(where: { $0.type == .todo && $0.text == name && !$0.checked }) { bs.append(line) }
        note.blocks = bs
        note.text = ["要買的器材", bs.plainText].filter { !$0.isEmpty }.joined(separator: "\n")
        note.updatedAt = Date()
        try? ctx.save()
        return note
    }
}

extension Array where Element == Block {
    /// 器材單統計（摘要卡、通知用）。
    var gearLines: [Block] { flattened.filter { $0.type == .gear } }
}
