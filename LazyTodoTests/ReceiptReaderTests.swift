import XCTest
@testable import LazyTodo

/// B4 收據備援解析＋模型結果檢查；B3 抽屜有沒有把握、模型回答對回抽屜名稱。
final class ReceiptReaderTests: XCTestCase {
    private let cal = Calendar.current
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 18))! }

    func testConvenienceStoreReceipt() {
        let text = """
        統一超商 世新門市
        電子發票證明聯
        115-12-09 14:32:10
        御飯糖 鮪魚 35
        拿鐵 大杯 55
        合計 90
        現金 100 找零 10
        """
        let g = ReceiptReader.fallback(text, now: now)
        XCTAssertEqual(g.total, 90)
        XCTAssertEqual(g.store, "統一超商 世新門市")
        XCTAssertEqual(g.date.map { cal.component(.day, from: $0) }, 9)
        XCTAssertEqual(g.date.map { cal.component(.year, from: $0) }, 2026)
    }

    func testLinePayScreenshot() {
        let text = """
        LINE Pay
        付款成功
        商店：路易莎咖啡 木柵店
        付款金額
        NT$ 145
        2026/12/10 08:15
        """
        let g = ReceiptReader.fallback(text, now: now)
        XCTAssertEqual(g.total, 145)
        XCTAssertEqual(g.store, "路易莎咖啡 木柵店")
        XCTAssertEqual(g.category, .food)
    }

    func testFutureDateIgnored() {
        XCTAssertNil(ReceiptReader.date(in: "2027/05/01", now: now))
        XCTAssertNotNil(ReceiptReader.date(in: "2026年12月1日", now: now))
    }

    func testMergeRejectsMadeUpTotal() {
        let text = "全家\n合計 120"
        var ai = ReceiptGuess(store: "全家便利商店", total: 999)
        ai.items = ["茶葉蛋", " "]
        let rule = ReceiptReader.fallback(text, now: now)
        let g = ReceiptReader.merge(ai: ai, rule: rule, text: text)
        XCTAssertEqual(g.total, 120, "收據上沒有 999，應改用規則抓到的合計")
        XCTAssertEqual(g.store, "全家便利商店")
        XCTAssertEqual(g.items, ["茶葉蛋"])
        XCTAssertTrue(g.byAI)

        ai.total = 120
        XCTAssertEqual(ReceiptReader.merge(ai: ai, rule: rule, text: text).total, 120)
    }

    func testListMatches() {
        var a = Block(.todo, text: "電池")
        a.checked = false
        var b = Block(.todo, text: "SD 卡")
        b.checked = true
        let c = Block(.todo, text: "膠帶")
        let m = ReceiptReader.matches(items: ["勁量電池 3號", "SD卡 64G"], blocks: [a, b, c], noteID: UUID())
        XCTAssertEqual(m.map(\.text), ["電池"], "已勾的 SD 卡不再列；膠帶沒買")
    }

    func testDrawerConfidence() {
        let food = Drawer(name: "想去想吃", keywords: ["餐廳", "咖啡"])
        let film = Drawer(name: "拍片", keywords: ["拍攝", "咖啡"])
        XCTAssertTrue(DrawerGuesser.isConfident(text: "這間餐廳好像不錯", drawers: [food, film]))
        XCTAssertFalse(DrawerGuesser.isConfident(text: "咖啡", drawers: [food, film]), "同分＝沒把握")
        XCTAssertFalse(DrawerGuesser.isConfident(text: "隨便寫寫", drawers: [food, film]), "沒命中＝沒把握")
    }

    func testDrawerNameMatch() {
        let names = ["想去想吃", "拍片", "技巧"]
        XCTAssertEqual(DrawerGuesser.match("「拍片」", in: names), "拍片")
        XCTAssertEqual(DrawerGuesser.match("想去想吃。", in: names), "想去想吃")
        XCTAssertNil(DrawerGuesser.match("都不像", in: names))
        XCTAssertNil(DrawerGuesser.match("旅遊", in: names))
    }
}
