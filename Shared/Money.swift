import Foundation
import SwiftData

// MARK: - 支出（錢只記在這裡；清單、器材單、專案都只「連到」這裡）

/// 一筆支出。金額一律新台幣整數元。
@Model
final class Expense {
    var id: UUID = UUID()
    var amount: Int = 0
    var title: String = ""
    var categoryKey: String = "other"
    var date: Date = Date()
    var projectID: UUID? = nil
    var paidBy: String = "我"              // 誰先付的
    var splitWith: [String] = []           // 平分給誰（含付錢的人自己）；空＝不分帳
    var sourceKind: String = "manual"      // manual／list／gear／receipt
    var sourceNoteID: UUID? = nil
    var sourceBlockID: UUID? = nil
    var isDeposit: Bool = false            // 押金：不算花費，但「押金待退」會顯示
    var depositReturned: Bool = false
    var receiptPhoto: String? = nil
    var memo: String = ""
    var createdAt: Date = Date()

    init(amount: Int, title: String, categoryKey: String = "other", date: Date = Date()) {
        self.amount = amount
        self.title = title
        self.categoryKey = categoryKey
        self.date = date
    }
}

extension Expense {
    var category: ExpenseCategory { ExpenseCategory(rawValue: categoryKey) ?? .other }
    /// 算進花費的（押金不算）。
    var countsAsSpending: Bool { !isDeposit }
    var isShared: Bool { !splitWith.isEmpty }
    var splitEntry: SplitEntry { SplitEntry(amount: amount, paidBy: paidBy, splitWith: splitWith) }
}

/// 支出分類（固定一組，之後再開放自訂）。
enum ExpenseCategory: String, CaseIterable, Identifiable, Codable {
    case food, transport, gearRent, props, venue, print, living, other
    var id: String { rawValue }

    var name: String {
        switch self {
        case .food: return "吃的"
        case .transport: return "交通"
        case .gearRent: return "器材租借"
        case .props: return "道具耗材"
        case .venue: return "場地"
        case .print: return "印刷"
        case .living: return "生活"
        case .other: return "其他"
        }
    }

    var icon: String {
        switch self {
        case .food: return "emoji:steaming_bowl"
        case .transport: return "emoji:bicycle"
        case .gearRent: return "emoji:movie_camera"
        case .props: return "emoji:palette"
        case .venue: return "emoji:house"
        case .print: return "emoji:bookmark_tabs"
        case .living: return "emoji:couch"
        case .other: return "emoji:money_bag"
        }
    }

    /// DrawerColor 的 key。
    var colorKey: String {
        switch self {
        case .food: return "orange"
        case .transport: return "blue"
        case .gearRent: return "purple"
        case .props: return "pink"
        case .venue: return "teal"
        case .print: return "yellow"
        case .living: return "green"
        case .other: return "gray"
        }
    }

    /// 依名稱猜分類的關鍵字（越前面越優先）。
    static let keywords: [(ExpenseCategory, [String])] = [
        (.gearRent, ["租器材", "器材租", "租借", "租金", "租機", "租鏡", "租燈", "租"]),
        (.transport, ["計程車", "uber", "Uber", "捷運", "公車", "客運", "高鐵", "台鐵", "火車", "加油", "油錢", "停車", "機票", "車資", "車費", "悠遊卡", "交通", "Gogoro", "YouBike"]),
        (.food, ["早餐", "午餐", "晚餐", "宵夜", "早午餐", "便當", "咖啡", "飲料", "手搖", "奶茶", "珍奶", "茶", "麵", "飯", "餐", "吃", "火鍋", "壽司", "拉麵", "麥當勞", "肯德基", "點心", "零食", "甜點", "水果", "滷味", "鹹酥雞", "便利商店"]),
        (.props, ["道具", "耗材", "電池", "膠帶", "記憶卡", "SD卡", "SD 卡", "色紙", "假血", "服裝", "化妝"]),
        (.venue, ["場地", "攝影棚", "棚租", "租棚", "教室"]),
        (.print, ["印刷", "影印", "列印", "輸出", "海報", "名片", "印"]),
        (.living, ["日用", "衛生紙", "洗髮", "沐浴", "房租", "水費", "電費", "電話費", "網路費", "生活"]),
    ]

    /// 從名稱猜分類；猜不到回傳 nil。
    static func guess(_ title: String) -> ExpenseCategory? {
        let lower = title.lowercased()
        for (cat, words) in keywords where words.contains(where: { lower.contains($0.lowercased()) }) {
            return cat
        }
        return nil
    }
}

/// 金額顯示：$1,234
enum MoneyText {
    private static let formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        f.maximumFractionDigits = 0
        return f
    }()

    static func amount(_ v: Int) -> String {
        (v < 0 ? "-$" : "$") + (formatter.string(from: NSNumber(value: abs(v))) ?? "\(abs(v))")
    }
}

// MARK: - 器材庫

/// 器材庫裡的一件器材。
@Model
final class GearItem {
    var id: UUID = UUID()
    var name: String = ""
    var icon: String = "emoji:camera"
    var group: String = "攝影"              // 攝影／收音／燈光／其他
    var owned: Bool = true                  // 自己有的；false＝通常要借或租
    var defaultOwnership: String = "own"    // own／borrow／rent
    var defaultLender: String = ""          // 預設跟誰借／哪家租
    var rentPerDay: Int = 0
    var deposit: Int = 0
    var sortIndex: Int = 0
    var createdAt: Date = Date()

    init(name: String, group: String = "攝影", icon: String = "emoji:camera") {
        self.name = name
        self.group = group
        self.icon = icon
    }
}

/// 套組：一次帶入一組器材（例如「訪談組」）。
@Model
final class GearKit {
    var id: UUID = UUID()
    var name: String = ""
    var icon: String = "emoji:briefcase"
    var itemIDsRaw: [String] = []           // GearItem 的 id
    var createdAt: Date = Date()

    init(name: String, itemIDs: [UUID] = []) {
        self.name = name
        self.itemIDsRaw = itemIDs.map(\.uuidString)
    }

    var itemIDs: [UUID] {
        get { itemIDsRaw.compactMap(UUID.init(uuidString:)) }
        set { itemIDsRaw = newValue.map(\.uuidString) }
    }
}

enum GearGroup {
    static let all = ["攝影", "收音", "燈光", "其他"]

    static func icon(_ g: String) -> String {
        switch g {
        case "攝影": return "emoji:movie_camera"
        case "收音": return "emoji:microphone"
        case "燈光": return "emoji:light_bulb"
        default: return "emoji:briefcase"
        }
    }

    /// 依名稱猜分組。
    static func guess(_ name: String) -> String {
        let s = name.lowercased()
        if ["麥", "mic", "收音", "錄音", "zoom", "rode", "耳機", "boom", "毛毛"].contains(where: { s.contains($0) }) { return "收音" }
        if ["燈", "light", "柔光", "反光", "aputure", "nanlite", "led"].contains(where: { s.contains($0) }) { return "燈光" }
        if ["相機", "鏡頭", "攝影", "腳架", "穩定器", "電池", "記憶卡", "sd", "cam", "lens", "fx", "a7", "gimbal", "濾鏡"].contains(where: { s.contains($0) }) { return "攝影" }
        return "其他"
    }
}

/// 器材單一行（`.gear` 區塊）的資料。
struct GearInfo: Codable, Equatable {
    var itemID: UUID? = nil
    var group: String = ""             // 空＝依名稱自動猜（攝影／收音／燈光／其他）
    var status: String = "need"        // need（要帶）／packed（已裝箱）／back（收工帶回）
    var ownership: String = "own"      // own（自己）／borrow（借）／rent（租）／buy（要買）
    var lender: String = ""
    var rentPerDay: Int = 0
    var rentDays: Int = 1
    var deposit: Int = 0
    var returnDate: Date? = nil
    var returned: Bool = false
    var todoID: UUID? = nil
    var expenseID: UUID? = nil
    var depositExpenseID: UUID? = nil

    init() {}

    // 欄位少了也照讀（之後加欄位不會讓舊資料讀不到）
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemID = try c.decodeIfPresent(UUID.self, forKey: .itemID)
        group = try c.decodeIfPresent(String.self, forKey: .group) ?? ""
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "need"
        ownership = try c.decodeIfPresent(String.self, forKey: .ownership) ?? "own"
        lender = try c.decodeIfPresent(String.self, forKey: .lender) ?? ""
        rentPerDay = try c.decodeIfPresent(Int.self, forKey: .rentPerDay) ?? 0
        rentDays = try c.decodeIfPresent(Int.self, forKey: .rentDays) ?? 1
        deposit = try c.decodeIfPresent(Int.self, forKey: .deposit) ?? 0
        returnDate = try c.decodeIfPresent(Date.self, forKey: .returnDate)
        returned = try c.decodeIfPresent(Bool.self, forKey: .returned) ?? false
        todoID = try c.decodeIfPresent(UUID.self, forKey: .todoID)
        expenseID = try c.decodeIfPresent(UUID.self, forKey: .expenseID)
        depositExpenseID = try c.decodeIfPresent(UUID.self, forKey: .depositExpenseID)
    }

    func resolvedGroup(_ name: String) -> String { group.isEmpty ? GearGroup.guess(name) : group }

    var rentTotal: Int { ownership == "rent" ? max(0, rentPerDay) * max(1, rentDays) : 0 }
    var isBorrowedOrRented: Bool { ownership == "borrow" || ownership == "rent" }

    static func ownershipName(_ o: String) -> String {
        switch o {
        case "borrow": return "借"
        case "rent": return "租"
        case "buy": return "要買"
        default: return "自己"
        }
    }
}

// MARK: - 每月預算

enum MoneySettings {
    static let monthlyBudgetKey = "lazytodo.monthlyBudget"

    /// 0＝不設預算。
    static var monthlyBudget: Int {
        get { SharedStore.defaults?.integer(forKey: monthlyBudgetKey) ?? UserDefaults.standard.integer(forKey: monthlyBudgetKey) }
        set {
            if let d = SharedStore.defaults { d.set(newValue, forKey: monthlyBudgetKey) }
            else { UserDefaults.standard.set(newValue, forKey: monthlyBudgetKey) }
        }
    }
}

// MARK: - 清單行（勾選區塊）的價錢

extension Block {
    /// 這行的小計（沒填價錢＝nil）。
    var lineTotal: Int? { price.map { $0 * max(1, qty ?? 1) } }
}

/// 清單筆記的合計（M1 合計卡用）。
struct ListTotals: Equatable {
    var remaining = 0          // 還沒勾的估計
    var remainingCount = 0
    var unpriced = 0           // 還沒填價錢（沒勾的）
    var bought = 0             // 勾掉的實際價
    var boughtCount = 0

    /// `spent` 傳入已連到支出的實際金額（expenseID → amount）；沒連到的用行上的價錢。
    static func compute(_ blocks: [Block], spent: [UUID: Int] = [:]) -> ListTotals {
        var t = ListTotals()
        func walk(_ bs: [Block]) {
            for b in bs {
                if b.type == .todo {
                    if b.checked {
                        t.boughtCount += 1
                        if let e = b.expenseID, let v = spent[e] { t.bought += v }
                        else { t.bought += b.lineTotal ?? 0 }
                    } else {
                        t.remainingCount += 1
                        if let v = b.lineTotal { t.remaining += v } else { t.unpriced += 1 }
                    }
                }
                walk(b.children)
            }
        }
        walk(blocks)
        return t
    }
}

// MARK: - 花費統計（花費頁、專案預算頁共用）

enum SpendStats {
    /// 這個月的第一天 00:00 與下個月第一天 00:00。
    static func monthRange(_ d: Date, calendar cal: Calendar = .current) -> (start: Date, end: Date) {
        let start = cal.date(from: cal.dateComponents([.year, .month], from: d)) ?? cal.startOfDay(for: d)
        let end = cal.date(byAdding: .month, value: 1, to: start) ?? start
        return (start, end)
    }

    struct CategoryTotal: Identifiable, Equatable {
        var category: ExpenseCategory
        var amount: Int
        var id: String { category.rawValue }
    }

    /// 各分類合計（大到小，0 的不列）。
    static func byCategory(_ items: [(ExpenseCategory, Int)]) -> [CategoryTotal] {
        var sums: [ExpenseCategory: Int] = [:]
        for (c, v) in items { sums[c, default: 0] += v }
        return ExpenseCategory.allCases.compactMap { c in
            guard let v = sums[c], v != 0 else { return nil }
            return CategoryTotal(category: c, amount: v)
        }
        .sorted { $0.amount > $1.amount }
    }

    /// 這個月剩下（含今天）平均一天還可以花多少；沒設預算回傳 nil，超支回傳 0。
    static func dailyAllowance(budget: Int, spent: Int, now: Date = Date(), calendar cal: Calendar = .current) -> Int? {
        guard budget > 0 else { return nil }
        let (_, end) = monthRange(now, calendar: cal)
        let days = max(1, cal.dateComponents([.day], from: cal.startOfDay(for: now), to: end).day ?? 1)
        return max(0, budget - spent) / days
    }

    struct CSVRow {
        var date: Date
        var title: String
        var category: String
        var amount: Int
        var project: String = ""
        var paidBy: String = "我"
        var memo: String = ""
    }

    /// 匯出 CSV（Excel 打得開，含 BOM）。
    static func csv(_ rows: [CSVRow]) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        func esc(_ s: String) -> String {
            s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
        }
        var out = ["日期,名稱,分類,金額,專案,誰付的,備註"]
        for r in rows {
            out.append([df.string(from: r.date), esc(r.title), esc(r.category), "\(r.amount)", esc(r.project), esc(r.paidBy), esc(r.memo)].joined(separator: ","))
        }
        return "\u{FEFF}" + out.joined(separator: "\n") + "\n"
    }
}
