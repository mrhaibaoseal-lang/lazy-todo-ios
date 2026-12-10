import XCTest
@testable import LazyTodo

/// B1 聰明輸入 AI 版：何時問模型、模型結果和規則合併、假引擎拆句、長文切段。
final class SmartSplitTests: XCTestCase {
    private let cal = Calendar.current
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))! } // 週三

    func testSimpleSentenceDoesNotAskModel() {
        XCTAssertFalse(SmartSplit.needsModel("週五交報告", now: now))
        XCTAssertFalse(SmartSplit.needsModel("買牛奶", now: now))
        XCTAssertFalse(SmartSplit.needsModel("https://example.com/a-very-long-link-here", now: now))
    }

    func testMixedSentenceAsksModel() {
        XCTAssertTrue(SmartSplit.needsModel("週五交報告還要買電池", now: now))           // 兩個動作詞
        XCTAssertTrue(SmartSplit.needsModel("明天午餐 120 元", now: now))               // 金額＋日期
        XCTAssertTrue(SmartSplit.needsModel("今天想到一個很棒的短片點子關於貓和雨天", now: now)) // 超過 15 字
    }

    func testResolveUsesRulesForDates() {
        let items = [
            AIInputItem(kind: .todo, title: "交報告", phrase: "週五交報告", amount: nil, category: nil, list: nil),
            AIInputItem(kind: .expense, title: "午餐", phrase: "午餐 120", amount: nil, category: nil, list: nil),
            AIInputItem(kind: .reminder, title: "看牙醫", phrase: "明天下午3點看牙醫", amount: nil, category: nil, list: nil),
            AIInputItem(kind: .note, title: "點子", phrase: "貓在雨天的短片", amount: nil, category: nil, list: nil),
        ]
        let d = SmartSplit.resolve(items, now: now)
        XCTAssertEqual(d.count, 4)

        XCTAssertEqual(d[0].kind, .todo)
        XCTAssertEqual(d[0].title, "交報告")
        XCTAssertEqual(d[0].date.map { cal.component(.day, from: $0) }, 11)

        XCTAssertEqual(d[1].kind, .expense)
        XCTAssertEqual(d[1].amount, 120)
        XCTAssertEqual(d[1].category, .food)

        XCTAssertEqual(d[2].kind, .reminder)
        XCTAssertTrue(d[2].hasTime)
        XCTAssertEqual(d[2].date.map { cal.component(.hour, from: $0) }, 15)
        XCTAssertEqual(d[2].date.map { cal.component(.day, from: $0) }, 10)

        XCTAssertEqual(d[3].kind, .note)
        XCTAssertEqual(d[3].title, "貓在雨天的短片")
    }

    func testExpenseCategoryFromModelAndMissingAmountBecomesTodo() {
        let items = [
            AIInputItem(kind: .expense, title: "計程車", phrase: "計程車花了 250", amount: 250, category: "交通", list: nil),
            AIInputItem(kind: .expense, title: "買底片", phrase: "買底片", amount: nil, category: nil, list: nil),
        ]
        let d = SmartSplit.resolve(items, now: now)
        XCTAssertEqual(d[0].category, .transport)
        XCTAssertEqual(d[0].amount, 250)
        XCTAssertEqual(d[1].kind, .todo)
        XCTAssertEqual(d[1].title, "買底片")
    }

    func testListAndFlagComeFromPhrase() {
        let items = [AIInputItem(kind: .todo, title: "交週報 #學校", phrase: "每週一交週報 #學校 !", amount: nil, category: nil, list: nil)]
        let d = SmartSplit.resolve(items, now: now)
        XCTAssertEqual(d[0].listName, "學校")
        XCTAssertTrue(d[0].flagged)
        XCTAssertTrue(d[0].rule.isRepeating)
        XCTAssertEqual(d[0].title, "交週報")
    }

    func testFakeEngineSplitsOnCommas() async throws {
        let items = try await FakeAIEngine().splitInput("週五交報告，午餐 120，買電池")
        XCTAssertEqual(items.map(\.kind), [.todo, .expense, .todo])
        XCTAssertEqual(items[1].amount, 120)
    }

    func testChunksSplitLongText() {
        let line = String(repeating: "字", count: 100)
        let text = Array(repeating: line, count: 40).joined(separator: "\n") // 約 4,000 字
        let parts = LocalAI.chunks(text, size: 1500)
        XCTAssertGreaterThanOrEqual(parts.count, 3)
        XCTAssertTrue(parts.allSatisfy { $0.count <= 1500 })
        XCTAssertEqual(parts.joined(separator: "\n").count, text.count)
        XCTAssertEqual(LocalAI.chunks("短短的"), ["短短的"])
        XCTAssertEqual(LocalAI.chunks("   "), [])
    }

    func testSummaryText() {
        XCTAssertEqual(SmartSplit.summary(.init(todos: 2, expenses: 1, notes: 0)), "存了 2 件待辦、1 筆花費")
    }
}
