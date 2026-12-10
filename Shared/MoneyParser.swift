import Foundation

/// 從一行字抓價錢與數量。
/// 例：「SD卡 64G 450 x2」→ 名稱 SD卡 64G、價錢 450、數量 2。
/// 含字母的數字（64G）、日期（12/25）、時間（15:00）不當價錢；有 `$`、`元`、`塊` 的一定當價錢。
enum MoneyParser {
    struct Line: Equatable {
        var title: String
        var price: Int?
        var qty: Int?
        /// 有明確寫出是錢（$、元、塊）
        var explicit = false
    }

    /// 數字後面接這些字就不是價錢（日期、時間、數量、容量…）。
    private static let notMoneyUnits: Set<Character> = [
        "年", "月", "日", "號", "点", "點", "時", "分", "秒", "歲", "天", "週", "周", "人", "次", "頁", "%", "％",
        "個", "件", "份", "包", "盒", "罐", "瓶", "組", "支", "顆", "張", "入", "雙", "台", "條", "捲", "片", "杯", "碗", "公",
        "折", "樓", "集", "級", "度", "小", "G", "g", "M", "m", "K", "k", "T", "吋", "寸",
    ]
    private static let qtyUnits = "個|件|份|包|盒|罐|瓶|組|支|顆|張|雙|台|條|捲|杯|碗"

    private static func normalize(_ s: String) -> String {
        var out = ""
        for ch in s {
            if let v = ch.unicodeScalars.first?.value, ch.unicodeScalars.count == 1, (0xFF10...0xFF19).contains(v) {
                out.append(Character(UnicodeScalar(v - 0xFF10 + 0x30)!))
            } else if ch == "＄" {
                out.append("$")
            } else if ch == "　" {
                out.append(" ")
            } else if ch == "＊" {
                out.append("*")
            } else {
                out.append(ch)
            }
        }
        return out
    }

    private static func firstMatch(_ pattern: String, in s: String) -> (range: Range<String.Index>, groups: [String?])? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
              let r = Range(m.range, in: s) else { return nil }
        let groups: [String?] = (0..<m.numberOfRanges).map { i in
            let g = m.range(at: i)
            return g.location == NSNotFound ? nil : ns.substring(with: g)
        }
        return (r, groups)
    }

    private static func int(_ s: String?) -> Int? {
        guard let s else { return nil }
        let digits = s.replacingOccurrences(of: ",", with: "")
        guard !digits.isEmpty, digits.count <= 7, let v = Int(digits) else { return nil }
        return v
    }

    private static func isNumberToken(_ t: String) -> Bool {
        t.range(of: #"^(\d{1,3}(,\d{3})+|\d+)$"#, options: .regularExpression) != nil
    }

    private static func cleanTitle(_ s: String) -> String {
        let parts = s.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var t = parts.joined(separator: " ")
        let junk = CharacterSet(charactersIn: " :：-—~～@＠,，、/|")
        t = t.trimmingCharacters(in: junk)
        return t
    }

    static func parseLine(_ raw: String) -> Line {
        var s = normalize(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        var price: Int?
        var qty: Int?
        var explicit = false

        // 1. 明確的價錢：$450、NT$450、450元、450 塊
        if let m = firstMatch(#"(?:NT\$|NTD\s?|\$)\s*(\d{1,3}(?:,\d{3})+|\d+)"#, in: s) ?? firstMatch(#"(\d{1,3}(?:,\d{3})+|\d+)\s*(?:元|塊錢|塊)"#, in: s),
           let v = int(m.groups[1]), v > 0 {
            price = v
            explicit = true
            s.replaceSubrange(m.range, with: " ")
        }

        // 2. 數量：x2、×2、*2、450x2、2個
        if let m = firstMatch(#"(?<![A-Za-z])[xX×*]\s?(\d{1,3})(?=\s|$)"#, in: s), let v = int(m.groups[1]), v > 0 {
            qty = v
            s.replaceSubrange(m.range, with: " ")
        } else if let m = firstMatch("(?:^|\\s)(\\d{1,3})\\s?(?:\(qtyUnits))(?=\\s|$)", in: s), let v = int(m.groups[1]), v > 0 {
            qty = v
            s.replaceSubrange(m.range, with: " ")
        }

        // 3. 沒寫明的價錢：獨立的一串數字（取最後一個），後面不能接單位
        if price == nil {
            var tokens = s.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            var picked: Int?
            for i in stride(from: tokens.count - 1, through: 0, by: -1) where isNumberToken(tokens[i]) {
                if i + 1 < tokens.count, let c = tokens[i + 1].first, notMoneyUnits.contains(c) { continue }
                if let v = int(tokens[i]), v > 0 { picked = i; price = v; break }
            }
            if let i = picked {
                tokens.remove(at: i)
                s = tokens.joined(separator: " ")
            } else if let m = firstMatch(#"(?<=\p{Han})(?<!第)(\d{2,7})$"#, in: s), let v = int(m.groups[1]), v > 0 {
                // 「咖啡65」：中文後面直接接的數字
                price = v
                s.replaceSubrange(m.range, with: " ")
            }
        }

        return Line(title: cleanTitle(s), price: price, qty: qty, explicit: explicit)
    }

    /// 今日輸入框：看起來是不是一筆支出（「午餐 120」「計程車 $250」「花 65 咖啡」）。
    /// 不確定就回傳 nil（不要誤判把待辦記成錢）。
    struct Spend: Equatable {
        var title: String
        var amount: Int
        var category: ExpenseCategory
    }

    static func detectExpense(_ raw: String, now: Date = Date()) -> Spend? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("\n"), text.count <= 30, LinkTools.firstURL(in: text) == nil else { return nil }
        var rest = normalize(text)
        var verb = false
        for v in ["花了", "付了", "花", "付"] where rest.hasPrefix(v) {
            rest = String(rest.dropFirst(v.count))
            verb = true
            break
        }
        let line = parseLine(rest)
        guard let price = line.price else { return nil }
        let explicit = line.explicit || verb
        let cat = ExpenseCategory.guess(line.title)
        guard explicit || cat != nil else { return nil }
        // 有日期又沒寫明是錢（例如「12/20 交 3 份」）多半是待辦
        if !explicit, DateParser.parse(text, now: now) != nil { return nil }
        let title = line.title.isEmpty ? (cat?.name ?? "支出") : line.title
        return Spend(title: title, amount: price * max(1, line.qty ?? 1), category: cat ?? .other)
    }

    /// 收據文字：抓「合計／總計／應付／實付」後面的金額；沒有就取最大的金額。
    static func receiptTotal(_ text: String) -> Int? {
        let lines = normalize(text).components(separatedBy: .newlines)
        let keys = ["總計", "合計", "應付", "實付", "總金額", "小計", "TOTAL", "Total", "total"]
        for key in keys {
            for (i, l) in lines.enumerated() where l.contains(key) {
                if let v = amounts(in: l).last { return v }
                if i + 1 < lines.count, let v = amounts(in: lines[i + 1]).first { return v }
            }
        }
        return lines.flatMap { amounts(in: $0) }.max()
    }

    private static func amounts(in line: String) -> [Int] {
        guard let re = try? NSRegularExpression(pattern: #"(?<![\d/:.])\$?\s?(\d{1,3}(?:,\d{3})+|\d{1,6})(?:\.\d{1,2})?(?![\d/:])"#) else { return [] }
        let ns = line as NSString
        return re.matches(in: line, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            int(ns.substring(with: m.range(at: 1)))
        }.filter { $0 > 0 }
    }
}
