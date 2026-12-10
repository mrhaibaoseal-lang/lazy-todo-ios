import XCTest
@testable import LazyTodo

final class MoneyParserTests: XCTestCase {
    private let cal = Calendar.current
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))! }

    func testPriceAndQty() {
        let r = MoneyParser.parseLine("SD卡 64G 450 x2")
        XCTAssertEqual(r.title, "SD卡 64G")
        XCTAssertEqual(r.price, 450)
        XCTAssertEqual(r.qty, 2)
    }

    func testAttachedQty() {
        let r = MoneyParser.parseLine("電池 120x4")
        XCTAssertEqual(r.title, "電池")
        XCTAssertEqual(r.price, 120)
        XCTAssertEqual(r.qty, 4)
    }

    func testLettersAreNotPrice() {
        let r = MoneyParser.parseLine("SD卡 64G")
        XCTAssertNil(r.price)
        XCTAssertEqual(r.title, "SD卡 64G")
    }

    func testExplicitMarkers() {
        XCTAssertEqual(MoneyParser.parseLine("膠帶 $35").price, 35)
        XCTAssertEqual(MoneyParser.parseLine("膠帶 35元").price, 35)
        XCTAssertEqual(MoneyParser.parseLine("膠帶 35 塊").price, 35)
        XCTAssertEqual(MoneyParser.parseLine("鏡頭 NT$1,200").price, 1200)
        XCTAssertTrue(MoneyParser.parseLine("膠帶 $35").explicit)
        XCTAssertEqual(MoneyParser.parseLine("膠帶 $35").title, "膠帶")
    }

    func testFullWidthDigits() {
        XCTAssertEqual(MoneyParser.parseLine("咖啡 ６５").price, 65)
    }

    func testDatesAndTimesAreNotPrice() {
        XCTAssertNil(MoneyParser.parseLine("12/25 聖誕禮物").price)
        XCTAssertNil(MoneyParser.parseLine("開會 15:00").price)
        XCTAssertNil(MoneyParser.parseLine("交 3 份報告").price)
        XCTAssertNil(MoneyParser.parseLine("2026 年計畫").price)
    }

    func testUnitQty() {
        let r = MoneyParser.parseLine("水 3瓶 25")
        XCTAssertEqual(r.qty, 3)
        XCTAssertEqual(r.price, 25)
        XCTAssertEqual(r.title, "水")
    }

    func testHanAttachedPrice() {
        let r = MoneyParser.parseLine("咖啡65")
        XCTAssertEqual(r.price, 65)
        XCTAssertEqual(r.title, "咖啡")
        XCTAssertNil(MoneyParser.parseLine("第12").price)
    }

    func testDetectExpense() {
        let a = MoneyParser.detectExpense("午餐 120", now: now)
        XCTAssertEqual(a?.amount, 120)
        XCTAssertEqual(a?.category, .food)
        XCTAssertEqual(a?.title, "午餐")

        let b = MoneyParser.detectExpense("計程車 $250", now: now)
        XCTAssertEqual(b?.amount, 250)
        XCTAssertEqual(b?.category, .transport)

        let c = MoneyParser.detectExpense("花 65 咖啡", now: now)
        XCTAssertEqual(c?.amount, 65)
        XCTAssertEqual(c?.title, "咖啡")
        XCTAssertEqual(c?.category, .food)
    }

    func testNotAnExpense() {
        XCTAssertNil(MoneyParser.detectExpense("週五交報告", now: now))
        XCTAssertNil(MoneyParser.detectExpense("讀第 3 章", now: now))
        XCTAssertNil(MoneyParser.detectExpense("明天下午3點開會", now: now))
        XCTAssertNil(MoneyParser.detectExpense("看 Dune 2", now: now))
        XCTAssertNil(MoneyParser.detectExpense("https://shopee.tw/x 450", now: now))
    }

    func testCategoryGuess() {
        XCTAssertEqual(ExpenseCategory.guess("高鐵"), .transport)
        XCTAssertEqual(ExpenseCategory.guess("租燈"), .gearRent)
        XCTAssertEqual(ExpenseCategory.guess("影印劇本"), .print)
        XCTAssertNil(ExpenseCategory.guess("某某東西"))
    }

    func testReceiptTotal() {
        let text = """
        全家便利商店
        2026/12/09 12:30
        御飯糰 35
        拿鐵 55
        合計 $90
        """
        XCTAssertEqual(MoneyParser.receiptTotal(text), 90)
        XCTAssertEqual(MoneyParser.receiptTotal("A 30\nB 1,250\nC 12"), 1250)
    }

    func testListTotals() {
        var a = Block(.todo, text: "SD卡"); a.price = 450; a.qty = 2
        var b = Block(.todo, text: "膠帶"); b.price = 35; b.checked = true
        var c = Block(.todo, text: "電池"); c.checked = true; c.price = 100; c.expenseID = UUID()
        let d = Block(.todo, text: "還沒填")
        let t = ListTotals.compute([a, b, c, d], spent: [c.expenseID!: 90])
        XCTAssertEqual(t.remaining, 900)
        XCTAssertEqual(t.remainingCount, 2)
        XCTAssertEqual(t.unpriced, 1)
        XCTAssertEqual(t.bought, 125)
        XCTAssertEqual(t.boughtCount, 2)
    }

    func testOldBlockJSONStillDecodes() throws {
        let json = #"[{"id":"\#(UUID().uuidString)","type":"todo","text":"舊的","body":"","checked":false,"collapsed":false,"children":[],"rows":[],"refMode":"sync"}]"#
        let bs = try JSONDecoder().decode([Block].self, from: Data(json.utf8))
        XCTAssertEqual(bs.first?.text, "舊的")
        XCTAssertNil(bs.first?.price)
    }

    func testFreshDropsLinks() {
        var b = Block(.todo, text: "x"); b.expenseID = UUID(); b.price = 10
        let f = b.fresh()
        XCTAssertNil(f.expenseID)
        XCTAssertEqual(f.price, 10)
    }
}

final class GearInfoTests: XCTestCase {
    func testDecodesEmptyAndOldData() throws {
        let g = try JSONDecoder().decode(GearInfo.self, from: Data("{}".utf8))
        XCTAssertEqual(g.status, "need")
        XCTAssertEqual(g.ownership, "own")
        XCTAssertEqual(g.rentDays, 1)
    }

    func testRentTotalOnlyWhenRenting() {
        var g = GearInfo()
        g.rentPerDay = 800; g.rentDays = 2
        XCTAssertEqual(g.rentTotal, 0)
        g.ownership = "rent"
        XCTAssertEqual(g.rentTotal, 1600)
        XCTAssertTrue(g.isBorrowedOrRented)
    }

    func testGroupGuess() {
        XCTAssertEqual(GearInfo().resolvedGroup("Rode 麥克風"), "收音")
        XCTAssertEqual(GearInfo().resolvedGroup("Aputure 300d 燈"), "燈光")
        XCTAssertEqual(GearInfo().resolvedGroup("FX3 相機"), "攝影")
        var g = GearInfo(); g.group = "其他"
        XCTAssertEqual(g.resolvedGroup("麥克風"), "其他")
    }

    func testGearBlockRoundTrip() throws {
        var b = Block.gearLine("FX3")
        b.gear?.ownership = "borrow"
        b.gear?.lender = "阿明"
        let data = try JSONEncoder().encode([b])
        let back = try JSONDecoder().decode([Block].self, from: data)
        XCTAssertEqual(back.first?.type, .gear)
        XCTAssertEqual(back.first?.gear?.lender, "阿明")
        XCTAssertNil(back.first?.fresh().gear?.todoID)
    }
}
