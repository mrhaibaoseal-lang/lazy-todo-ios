import Foundation
import SwiftData

/// 模型（或假引擎）拆出來的一件事。日期不讓模型換算：留在 phrase 裡交給 DateParser。
struct AIInputItem: Equatable {
    enum Kind: String, CaseIterable { case todo, expense, reminder, note }
    var kind: Kind
    var title: String
    /// 原句裡屬於這件的那一段（含日期、時間、金額）
    var phrase: String
    var amount: Int?
    var category: String?
    var list: String?
}

/// 確認卡上的一列。
struct SplitDraft: Identifiable, Equatable {
    var id = UUID()
    var include = true
    var kind: AIInputItem.Kind
    var title: String
    var date: Date?
    var hasTime = false
    var amount: Int?
    var category: ExpenseCategory = .other
    var listName: String?
    var flagged = false
    var rule = RepeatRule()

    var kindName: String {
        switch kind {
        case .todo: return "待辦"
        case .expense: return "花費"
        case .reminder: return "提醒"
        case .note: return "筆記"
        }
    }

    var kindIcon: String {
        switch kind {
        case .todo: return "checkmark.circle"
        case .expense: return "dollarsign.circle"
        case .reminder: return "bell"
        case .note: return "note.text"
        }
    }
}

/// B1 聰明輸入 AI 版：什麼時候問模型、模型結果怎麼和規則合併、怎麼存。
enum SmartSplit {
    /// 會讓人覺得「這句有好幾件事」的動作詞。
    static let actionWords = ["交", "買", "去", "寫", "繳", "訂", "約", "拿", "還", "借", "印", "做", "回", "打給", "傳", "記得", "提醒", "花了", "付了", "剪", "拍", "讀", "考", "報名", "預約"]
    static let separators = #"[，,；;。]|還有|然後|另外|順便|再來"#

    /// 送出時要不要問模型。簡單句照舊直接存（不用等）。
    static func needsModel(_ raw: String, now: Date = Date()) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 200, LinkTools.firstURL(in: text) == nil else { return false }
        guard text.components(separatedBy: .newlines).count <= 3 else { return false }
        let verbs = actionWords.reduce(0) { n, w in n + text.components(separatedBy: w).count - 1 }
        let hasMoney = text.range(of: #"(\d+\s*(元|塊))|[$＄]\s*\d+|花了?\s*\d+"#, options: .regularExpression) != nil
        let hasDate = DateParser.parse(text, now: now) != nil
        if verbs >= 2 { return true }
        if hasMoney && hasDate { return true }
        return text.count > 15
    }

    /// 規則版拆句（假引擎、測試用；真的模型不可用時 App 維持原本的單件行為）。
    static func ruleSplit(_ raw: String, now: Date = Date()) -> [AIInputItem] {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = text.replacingOccurrences(of: separators, with: "\n", options: .regularExpression)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.map { p in
            if let s = MoneyParser.detectExpense(p, now: now) {
                return AIInputItem(kind: .expense, title: s.title, phrase: p, amount: s.amount, category: s.category.name, list: nil)
            }
            let r = TodoInput.parse(p, now: now)
            if r.date != nil { return AIInputItem(kind: r.hasTime ? .reminder : .todo, title: r.title, phrase: p, amount: nil, category: nil, list: r.listName) }
            if actionWords.contains(where: { p.contains($0) }) { return AIInputItem(kind: .todo, title: r.title, phrase: p, amount: nil, category: nil, list: r.listName) }
            return AIInputItem(kind: .note, title: p, phrase: p, amount: nil, category: nil, list: nil)
        }
    }

    /// 模型結果＋規則：日期、重複、#清單、! 一律由規則從 phrase 解析；金額模型沒給就用 MoneyParser。
    static func resolve(_ items: [AIInputItem], now: Date = Date()) -> [SplitDraft] {
        items.compactMap { item in
            let phrase = item.phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            let source = phrase.isEmpty ? item.title : phrase
            var title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !source.isEmpty || !title.isEmpty else { return nil }

            switch item.kind {
            case .expense:
                let line = MoneyParser.parseLine(source)
                let amount = item.amount.flatMap { $0 > 0 ? $0 : nil } ?? line.price.map { $0 * max(1, line.qty ?? 1) }
                if let amount {
                    if title.isEmpty { title = line.title }
                    let cat = ExpenseCategory.allCases.first { $0.name == item.category }
                        ?? ExpenseCategory.guess(title) ?? ExpenseCategory.guess(source) ?? .other
                    let day = DateParser.parse(source, now: now).map(\.date).flatMap { $0 <= now ? $0 : nil } ?? now
                    var d = SplitDraft(kind: .expense, title: String((title.isEmpty ? cat.name : title).prefix(40)))
                    d.amount = amount
                    d.category = cat
                    d.date = day
                    return d
                }
                // 沒有金額就不是花費，當待辦
                fallthrough
            case .todo, .reminder:
                let r = TodoInput.parse(source, now: now)
                if title.isEmpty || title == source { title = r.title }
                // 模型給的標題如果還帶著 #清單 或 !，拿掉
                title = title.replacingOccurrences(of: #"[#＃]\S+"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: CharacterSet(charactersIn: " !！"))
                var d = SplitDraft(kind: (r.hasTime && item.kind == .reminder) ? .reminder : .todo, title: String((title.isEmpty ? r.title : title).prefix(80)))
                d.date = r.date
                d.hasTime = r.hasTime
                d.rule = r.rule
                d.listName = r.listName ?? item.list
                d.flagged = r.flagged
                return d
            case .note:
                return SplitDraft(kind: .note, title: String(source.prefix(500)))
            }
        }
    }

    struct Saved: Equatable { var todos = 0; var expenses = 0; var notes = 0 }

    /// 「全部存起來」：只存勾著的。
    @MainActor
    @discardableResult
    static func save(_ drafts: [SplitDraft], in ctx: ModelContext) -> Saved {
        var saved = Saved()
        let lists = (try? ctx.fetch(FetchDescriptor<TodoList>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        let drawers = (try? ctx.fetch(FetchDescriptor<Drawer>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        for d in drafts where d.include {
            let title = d.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            switch d.kind {
            case .expense:
                guard let a = d.amount, a > 0 else { continue }
                let e = Expense(amount: a, title: title, categoryKey: d.category.rawValue, date: d.date ?? Date())
                ctx.insert(e)
                saved.expenses += 1
            case .todo, .reminder:
                let t = TodoItem(title: title, dueDate: d.date, hasTime: d.hasTime)
                t.isFlagged = d.flagged
                t.rule = d.rule
                if let n = d.listName {
                    t.list = lists.first { $0.name == n } ?? lists.first { $0.name.contains(n) || n.contains($0.name) }
                }
                ctx.insert(t)
                saved.todos += 1
            case .note:
                let n = Note(text: title)
                n.drawer = DrawerGuesser.guess(text: title, url: nil, drawers: drawers)
                ctx.insert(n)
                saved.notes += 1
            }
        }
        try? ctx.save()
        if saved.todos > 0 { Task { await ReviewScheduler.reschedule(ctx) } }
        return saved
    }

    static func summary(_ s: Saved) -> String {
        var parts: [String] = []
        if s.todos > 0 { parts.append("\(s.todos) 件待辦") }
        if s.expenses > 0 { parts.append("\(s.expenses) 筆花費") }
        if s.notes > 0 { parts.append("\(s.notes) 則筆記") }
        return parts.isEmpty ? "沒有存任何東西" : "存了 " + parts.joined(separator: "、")
    }
}
