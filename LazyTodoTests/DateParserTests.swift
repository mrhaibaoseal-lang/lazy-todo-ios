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

    // MARK: Muse 檢查出來的漏洞（2026-12）

    func testMinutesAfterHour() {
        XCTAssertEqual(DateParser.parse("明天晚上8點30分看電影", now: now)?.date, day(2026, 12, 10, 20, 30))
        XCTAssertEqual(DateParser.parse("明天下午3點15開會", now: now)?.date, day(2026, 12, 10, 15, 15))
        XCTAssertEqual(DateParser.parse("明天下午3點半", now: now)?.date, day(2026, 12, 10, 15, 30))
        XCTAssertEqual(DateParser.parse("明天下午3點", now: now)?.date, day(2026, 12, 10, 15), "沒寫分鐘還是整點")
    }

    func testFullYear() {
        XCTAssertEqual(DateParser.parse("2027/1/16 交企劃", now: now)?.date, day(2027, 1, 16))
        XCTAssertEqual(DateParser.parse("2027-01-16", now: now)?.date, day(2027, 1, 16))
        XCTAssertEqual(DateParser.parse("2027年1月16日 開拍", now: now)?.date, day(2027, 1, 16))
        XCTAssertEqual(DateParser.parse("2026.12.25", now: now)?.date, day(2026, 12, 25))
        XCTAssertNil(DateParser.parse("2027/2/30", now: now), "不存在的日期不要亂算")
    }

    func testMorningEveningPeriods() {
        XCTAssertEqual(DateParser.parse("明天凌晨1點", now: now)?.date, day(2026, 12, 10, 1))
        XCTAssertEqual(DateParser.parse("明天傍晚6點半", now: now)?.date, day(2026, 12, 10, 18, 30))
        XCTAssertEqual(DateParser.parse("明天半夜11點", now: now)?.date, day(2026, 12, 10, 23))
        XCTAssertEqual(DateParser.parse("明天清晨5點", now: now)?.date, day(2026, 12, 10, 5))
    }

    func testBareHourNeedsDay() {
        XCTAssertEqual(DateParser.parse("明天9點集合", now: now)?.date, day(2026, 12, 10, 9))
        XCTAssertEqual(DateParser.parse("12/20 9點半到", now: now)?.date, day(2026, 12, 20, 9, 30))
        XCTAssertNil(DateParser.parse("第3點要改", now: now), "沒有日期的單獨幾點不算")
        XCTAssertEqual(DateParser.parse("明天改第3點", now: now)?.hasTime, false, "「第3點」不是時間")
    }

    func testChineseNumerals() {
        XCTAssertEqual(DateParser.parse("明天下午三點開會", now: now)?.date, day(2026, 12, 10, 15))
        XCTAssertEqual(DateParser.parse("明天晚上八點半", now: now)?.date, day(2026, 12, 10, 20, 30))
        XCTAssertEqual(DateParser.parse("十二月二十五日 聖誕節", now: now)?.date, day(2026, 12, 25))
        XCTAssertEqual(DateParser.parse("三天後交", now: now)?.date, day(2026, 12, 12))
        XCTAssertEqual(DateParser.parse("明天兩點", now: now)?.date, day(2026, 12, 10, 2))
        // 「週三點名」是週三，不是三點
        let r = DateParser.parse("週三點名", now: now)
        XCTAssertEqual(r?.date, day(2026, 12, 9))
        XCTAssertEqual(r?.hasTime, false)
        XCTAssertEqual(DateParser.normalizeNumerals("差一點忘了"), "差一點忘了")
        XCTAssertEqual(DateParser.parseTime("每天晚上十點")?.hour, 22)
    }
}
