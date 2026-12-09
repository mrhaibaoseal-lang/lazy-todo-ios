import XCTest
@testable import LazyTodo

/// 日期解析：固定「現在」＝ 2026-12-09（週三）12:00，結果才不會隨執行日期變動。
final class DateParserTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        return c
    }()

    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))! }

    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int? = nil, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: h == nil ? nil : mi))!
    }

    func testTodayTomorrow() {
        XCTAssertEqual(DateParser.parse("今天交報告", now: now)?.date, day(2026, 12, 9))
        XCTAssertEqual(DateParser.parse("明天交報告", now: now)?.date, day(2026, 12, 10))
        XCTAssertEqual(DateParser.parse("後天開會", now: now)?.date, day(2026, 12, 11))
        XCTAssertEqual(DateParser.parse("大後天", now: now)?.date, day(2026, 12, 12))
    }

    func testDaysLater() {
        XCTAssertEqual(DateParser.parse("3天後", now: now)?.date, day(2026, 12, 12))
    }

    func testWeekdays() {
        // 週三 12/9：本週五 = 12/11，下週三 = 12/16
        XCTAssertEqual(DateParser.parse("週五前交統計報告", now: now)?.date, day(2026, 12, 11))
        XCTAssertEqual(DateParser.parse("下週三開會", now: now)?.date, day(2026, 12, 16))
        // 本週一已過 → 排到下週一
        XCTAssertEqual(DateParser.parse("週一交報告", now: now)?.date, day(2026, 12, 14))
    }

    func testMonthDay() {
        XCTAssertEqual(DateParser.parse("12/25 聖誕節", now: now)?.date, day(2026, 12, 25))
        XCTAssertEqual(DateParser.parse("12月25日 聖誕節", now: now)?.date, day(2026, 12, 25))
        // 剛過幾天的日期仍算今年（不要跳到明年）
        XCTAssertEqual(DateParser.parse("12/8 劇本", now: now)?.date, day(2026, 12, 8))
        // 已過很久的日期才算明年
        XCTAssertEqual(DateParser.parse("1/5 開學", now: now)?.date, day(2027, 1, 5))
    }

    func testTime() {
        let r = DateParser.parse("下週三下午3點開會", now: now)
        XCTAssertEqual(r?.date, day(2026, 12, 16, 15))
        XCTAssertEqual(r?.hasTime, true)
        XCTAssertEqual(DateParser.parse("明天晚上8:30", now: now)?.date, day(2026, 12, 10, 20, 30))
        XCTAssertEqual(DateParser.parse("明天14:00", now: now)?.date, day(2026, 12, 10, 14))
    }

    func testNoDate() {
        XCTAssertNil(DateParser.parse("買牛奶", now: now))
        XCTAssertNil(DateParser.parse("隨便寫寫", now: now))
    }

    func testRequireDayIgnoresBareTime() {
        // 截圖狀態列的「4:26」不能當成待辦
        XCTAssertNil(DateParser.parse("4:26", now: now, requireDay: true))
        XCTAssertNotNil(DateParser.parse("明天 4:26", now: now, requireDay: true))
    }

    func testParseTimeOnly() {
        XCTAssertEqual(DateParser.parseTime("每週一 下午3點")?.hour, 15)
        XCTAssertEqual(DateParser.parseTime("9點半")?.minute, 30)
        XCTAssertNil(DateParser.parseTime("每週一交報告"))
    }
}
