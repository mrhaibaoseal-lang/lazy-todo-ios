import Foundation
import SwiftData
import UIKit

/// B4 收據、截圖記一筆：OCR → 模型取店家／合計／日期／類別／品項 → 確認頁。
/// 模型不可用：MoneyParser 抓「付款金額／合計／總計」＋第一行當店名。
struct ReceiptGuess: Equatable {
    var store: String = ""
    var total: Int?
    var date: Date?
    var category: ExpenseCategory = .other
    var items: [String] = []
    var byAI = false
}

/// 「要買」清單裡和收據品項相似的一行（預設勾「順便打勾」）。
struct ListMatch: Identifiable, Equatable {
    var id: UUID { blockID }
    var noteID: UUID
    var blockID: UUID
    var text: String
    var item: String
}

enum ReceiptReader {
    /// 轉帳、LINE Pay、街口截圖的金額欄位（比「合計」優先）。
    static let paymentKeys = ["付款金額", "支付金額", "轉帳金額", "交易金額", "實付金額", "付款總額", "扣款金額", "消費金額"]
    private static let junkStoreWords = ["電子發票", "證明聯", "收據", "發票", "統一編號", "統編", "交易明細", "付款成功", "轉帳成功", "交易成功", "明細", "LINE Pay", "街口支付"]

    /// 規則版（模型不可用時、也拿來檢查模型有沒有亂編金額）。
    static func fallback(_ text: String, now: Date = Date()) -> ReceiptGuess {
        var g = ReceiptGuess()
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        // 金額：先找付款截圖的欄位，再找收據合計
        outer: for key in paymentKeys {
            for (i, l) in lines.enumerated() where l.contains(key) {
                if let v = amounts(in: l.replacingOccurrences(of: key, with: " ")).last { g.total = v; break outer }
                if i + 1 < lines.count, let v = amounts(in: lines[i + 1]).first { g.total = v; break outer }
            }
        }
        if g.total == nil { g.total = MoneyParser.receiptTotal(text) }

        // 店名：「商店／店家／收款方：xxx」優先，否則第一行像名字的
        for l in lines {
            if let r = l.range(of: #"^(商店|店家|收款方|收款人|付款對象|商家)\s*[:：]?\s*"#, options: .regularExpression) {
                let v = String(l[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !v.isEmpty { g.store = v; break }
            }
        }
        if g.store.isEmpty {
            g.store = lines.first { l in
                let digits = l.filter(\.isNumber).count
                return l.count >= 2 && digits * 2 < l.count && !junkStoreWords.contains(where: { l.contains($0) })
                    && l.range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression) == nil
            } ?? ""
        }
        g.store = String(g.store.prefix(30))
        g.date = date(in: text, now: now)
        g.category = ExpenseCategory.guess(g.store) ?? ExpenseCategory.guess(text) ?? .other
        return g
    }

    /// 收據上的日期：2026-12-10、2026/12/10、115/12/10（民國）、2026年12月10日。未來的日期不算。
    static func date(in text: String, now: Date = Date()) -> Date? {
        guard let re = try? NSRegularExpression(pattern: #"(?<!\d)(\d{4}|1\d{2})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})"#) else { return nil }
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard var y = Int(ns.substring(with: m.range(at: 1))),
                  let mo = Int(ns.substring(with: m.range(at: 2))),
                  let d = Int(ns.substring(with: m.range(at: 3))) else { continue }
            if y < 1000 { y += 1911 }
            guard (1...12).contains(mo), (1...31).contains(d), (2000...2100).contains(y),
                  let date = Calendar.current.date(from: DateComponents(year: y, month: mo, day: d, hour: 12)) else { continue }
            if date <= now.addingTimeInterval(86_400) { return date }
        }
        return nil
    }

    private static func amounts(in line: String) -> [Int] {
        guard let re = try? NSRegularExpression(pattern: #"(?<![\d/:.])\$?\s?(\d{1,3}(?:,\d{3})+|\d{1,6})(?:\.\d{1,2})?(?![\d/:])"#) else { return [] }
        let ns = line as NSString
        return re.matches(in: line, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            Int(ns.substring(with: m.range(at: 1)).replacingOccurrences(of: ",", with: ""))
        }.filter { $0 > 0 }
    }

    /// 模型結果＋規則：模型的金額如果在 OCR 文字裡找不到（可能是編的），改用規則的金額。
    static func merge(ai: ReceiptGuess, rule: ReceiptGuess, text: String) -> ReceiptGuess {
        var g = ai
        g.byAI = true
        let digits = text.replacingOccurrences(of: ",", with: "")
        if let t = ai.total, t > 0, digits.contains(String(t)) {
            g.total = t
        } else {
            g.total = rule.total
        }
        if g.store.trimmingCharacters(in: .whitespaces).isEmpty { g.store = rule.store }
        if g.date == nil { g.date = rule.date }
        if g.category == .other { g.category = rule.category }
        g.items = g.items.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return g
    }

    /// 讀一張收據照片：存檔、OCR、（可以的話）問模型。
    static func read(_ data: Data) async -> (guess: ReceiptGuess, photo: String?, text: String) {
        let name = PhotoStore.save(data: data)
        var text = ""
        if let img = UIImage(data: data) { text = await OCR.recognize(img) }
        return (await guess(text), name, text)
    }

    /// 已經存好的照片（分享選單丟進來的）。
    static func read(photo name: String) async -> ReceiptGuess? {
        guard let img = PhotoStore.load(name) else { return nil }
        return await guess(await OCR.recognize(img))
    }

    static func guess(_ text: String) async -> ReceiptGuess {
        let rule = fallback(text)
        guard !text.isEmpty, let engine = LocalAI.engine(for: .receipt) else { return rule }
        guard let ai = try? await engine.readReceipt(String(text.prefix(3000))) else { return rule }
        return merge(ai: ai, rule: rule, text: text)
    }

    /// 品項名稱和「要買」清單（或指定的那則筆記）裡還沒勾的行相似（包含關係）→ 列出來。
    static func matches(items: [String], in notes: [Note]) -> [ListMatch] {
        notes.filter { !$0.isGone && $0.hasBlocks }.flatMap { matches(items: items, blocks: $0.blocks, noteID: $0.id) }
    }

    static func matches(items: [String], blocks: [Block], noteID: UUID) -> [ListMatch] {
        let names = items.map { $0.lowercased().replacingOccurrences(of: " ", with: "") }.filter { $0.count >= 2 }
        guard !names.isEmpty else { return [] }
        var out: [ListMatch] = []
        for b in blocks.flattened where b.type == .todo && !b.checked {
            let t = b.text.lowercased().replacingOccurrences(of: " ", with: "")
            guard t.count >= 2 else { continue }
            if let hit = names.first(where: { $0.contains(t) || t.contains($0) }) {
                out.append(ListMatch(noteID: noteID, blockID: b.id, text: b.text, item: hit))
            }
        }
        return out
    }

    /// 把清單那幾行打勾（不另外記錢：錢已經記在這張收據）。
    @MainActor
    static func tick(_ ids: Set<UUID>, expense: UUID, in notes: [Note], ctx: ModelContext) {
        guard !ids.isEmpty else { return }
        for n in notes where !n.isGone && n.hasBlocks {
            var bs = n.blocks
            var changed = false
            func walk(_ arr: inout [Block]) {
                for i in arr.indices {
                    if ids.contains(arr[i].id), !arr[i].checked { arr[i].checked = true; arr[i].expenseID = expense; changed = true }
                    walk(&arr[i].children)
                }
            }
            walk(&bs)
            if changed { n.blocks = bs; n.updatedAt = Date() }
        }
        try? ctx.save()
    }
}
