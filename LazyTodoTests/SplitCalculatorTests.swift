import XCTest
@testable import LazyTodo

final class SplitCalculatorTests: XCTestCase {
    func testSharesRemainder() {
        let s = SplitCalculator.shares(100, among: ["我", "阿明", "小美"])
        XCTAssertEqual(s.values.reduce(0, +), 100)
        XCTAssertEqual(Set(s.values), [33, 34])
    }

    func testSimpleSplit() {
        let entries = [
            SplitEntry(amount: 300, paidBy: "我", splitWith: ["我", "阿明", "小美"]),
        ]
        let bal = SplitCalculator.balances(entries)
        XCTAssertEqual(bal["我"], 200)
        XCTAssertEqual(bal["阿明"], -100)
        XCTAssertEqual(bal["小美"], -100)
        let t = SplitCalculator.settle(bal)
        XCTAssertEqual(t.count, 2)
        XCTAssertTrue(t.allSatisfy { $0.to == "我" && $0.amount == 100 })
    }

    func testNotSharedIgnored() {
        let entries = [SplitEntry(amount: 500, paidBy: "我", splitWith: [])]
        XCTAssertTrue(SplitCalculator.settle(entries).isEmpty)
    }

    func testMinimalTransfers() {
        // 我墊 600（三人分），阿明墊 300（三人分）→ 每人 300：我 +300、阿明 0、小美 -300
        let entries = [
            SplitEntry(amount: 600, paidBy: "我", splitWith: ["我", "阿明", "小美"]),
            SplitEntry(amount: 300, paidBy: "阿明", splitWith: ["我", "阿明", "小美"]),
        ]
        let t = SplitCalculator.settle(entries)
        XCTAssertEqual(t, [SplitCalculator.Transfer(from: "小美", to: "我", amount: 300)])
    }

    func testBalancesSumToZero() {
        let entries = [
            SplitEntry(amount: 1001, paidBy: "A", splitWith: ["A", "B", "C"]),
            SplitEntry(amount: 457, paidBy: "B", splitWith: ["B", "C"]),
            SplitEntry(amount: 89, paidBy: "C", splitWith: ["A", "C", "D"]),
        ]
        let bal = SplitCalculator.balances(entries)
        XCTAssertEqual(bal.values.reduce(0, +), 0)
        let transfers = SplitCalculator.settle(bal)
        var after = bal
        for t in transfers { after[t.from, default: 0] += t.amount; after[t.to, default: 0] -= t.amount }
        XCTAssertTrue(after.values.allSatisfy { $0 == 0 })
        XCTAssertLessThanOrEqual(transfers.count, bal.count - 1)
    }

    func testSummaryMeFirst() {
        let s = SplitCalculator.summary([SplitEntry(amount: 200, paidBy: "阿明", splitWith: ["我", "阿明"])], members: ["小美"])
        XCTAssertEqual(s.first?.name, "我")
        XCTAssertEqual(s.first { $0.name == "阿明" }?.paid, 200)
        XCTAssertEqual(s.first { $0.name == "我" }?.balance, -100)
    }

    func testDailyAllowance() {
        let cal = Calendar(identifier: .gregorian)
        let d = cal.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 10))!
        // 12/22～12/31 共 10 天
        XCTAssertEqual(SpendStats.dailyAllowance(budget: 10000, spent: 9000, now: d, calendar: cal), 100)
        XCTAssertEqual(SpendStats.dailyAllowance(budget: 1000, spent: 2000, now: d, calendar: cal), 0)
        XCTAssertNil(SpendStats.dailyAllowance(budget: 0, spent: 10, now: d, calendar: cal))
    }

    func testCSVEscapes() {
        let csv = SpendStats.csv([.init(date: Date(timeIntervalSince1970: 0), title: "a,b", category: "吃的", amount: 10)])
        XCTAssertTrue(csv.contains("\"a,b\""))
    }

    func testLineText() {
        let txt = SplitCalculator.lineText(project: "畢製", categoryTotals: [("場地", 3000)], total: 3000,
                                           transfers: [.init(from: "阿明", to: "我", amount: 1000)])
        XCTAssertTrue(txt.contains("阿明 → 我 $1,000"))
        XCTAssertTrue(txt.contains("$3,000"))
    }
}

extension SplitCalculatorTests {
    func testByCategory() {
        let r = SpendStats.byCategory([(.food, 100), (.transport, 300), (.food, 50), (.other, 0)])
        XCTAssertEqual(r.map(\.category), [.transport, .food])
        XCTAssertEqual(r.last?.amount, 150)
    }
}
