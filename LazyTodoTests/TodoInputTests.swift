import XCTest
@testable import LazyTodo

final class TodoInputTests: XCTestCase {
    private let cal = Calendar.current
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))! }

    func testPlainTitle() {
        let r = TodoInput.parse("買牛奶", now: now)
        XCTAssertEqual(r.title, "買牛奶")
        XCTAssertNil(r.date)
        XCTAssertFalse(r.flagged)
        XCTAssertNil(r.listName)
        XCTAssertFalse(r.rule.isRepeating)
    }

    func testFlagAndList() {
        let r = TodoInput.parse("交週報 #學校 !", now: now)
        XCTAssertEqual(r.listName, "學校")
        XCTAssertTrue(r.flagged)
        XCTAssertEqual(r.title, "交週報")
    }

    func testFullWidthFlag() {
        XCTAssertTrue(TodoInput.parse("交報告！", now: now).flagged)
    }

    func testRepeatRules() {
        XCTAssertEqual(TodoInput.repeatRule(in: "每天運動").rule.kind, .daily)
        XCTAssertEqual(TodoInput.repeatRule(in: "每年生日").rule.kind, .yearly)
        let weekly = TodoInput.repeatRule(in: "每週一三五 健身").rule
        XCTAssertEqual(weekly.kind, .weekly)
        XCTAssertEqual(weekly.weekdays, [1, 3, 5])
        let workdays = TodoInput.repeatRule(in: "平日打卡").rule
        XCTAssertEqual(workdays.weekdays, [1, 2, 3, 4, 5])
        let monthly = TodoInput.repeatRule(in: "每月5號繳房租")
        XCTAssertEqual(monthly.rule.kind, .monthly)
        XCTAssertEqual(monthly.monthlyDay, 5)
        XCTAssertFalse(TodoInput.repeatRule(in: "交報告").rule.isRepeating)
    }

    func testWeeklyHasFutureDate() {
        let r = TodoInput.parse("每週一 9點交週報 #學校 !", now: now)
        XCTAssertTrue(r.rule.isRepeating)
        XCTAssertTrue(r.hasTime)
        XCTAssertNotNil(r.date)
        if let d = r.date { XCTAssertGreaterThanOrEqual(d, now) }
        XCTAssertEqual(r.listName, "學校")
        XCTAssertTrue(r.flagged)
    }

    func testRepeatRuleRawRoundTrip() {
        let rule = RepeatRule(kind: .weekly, weekdays: [5, 1, 3])
        XCTAssertEqual(RepeatRule(raw: rule.raw), rule)
        XCTAssertEqual(RepeatRule(raw: "daily").kind, .daily)
        XCTAssertEqual(RepeatRule(raw: "weekly:").kind, .none)   // 沒有指定星期＝不重複
    }

    func testDatedTodo() {
        let r = TodoInput.parse("明天交報告", now: now)
        XCTAssertEqual(r.date, cal.date(from: DateComponents(year: 2026, month: 12, day: 10)))
    }
}
