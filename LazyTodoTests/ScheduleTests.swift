import XCTest
@testable import LazyTodo

/// 日期表解析（貼「12/8 劇本、暫訂12/15拍攝日…」）與重貼比對。
final class ScheduleTests: XCTestCase {
    private let cal = Calendar.current
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 12))! }
    private func d(_ m: Int, _ day: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: day))! }

    func testParsesLines() {
        let list = ScheduleParser.parse("12/8 劇本\n暫訂12/15拍攝日\n12/20 交片", now: now)
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list.map(\.title), ["劇本", "拍攝日", "交片"])
        XCTAssertEqual(list.map(\.date), [d(12, 8), d(12, 15), d(12, 20)])
        XCTAssertEqual(list.map(\.tentative), [false, true, false])
    }

    func testSplitsMultipleDatesInOneLine() {
        let list = ScheduleParser.parse("12/8 劇本 12/15 拍攝日", now: now)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.first?.title, "劇本")
        XCTAssertEqual(list.last?.title, "拍攝日")
    }

    func testIgnoresLinesWithoutDate() {
        XCTAssertTrue(ScheduleParser.parse("只是一段說明文字", now: now).isEmpty)
    }

    func testKeywordMapsToTemplate() {
        let list = ScheduleParser.parse("12/8 劇本", now: now)
        XCTAssertEqual(list.first?.templateID, "script")
    }

    func testSortedByDate() {
        let list = ScheduleParser.parse("12/20 交片\n12/8 劇本", now: now)
        XCTAssertEqual(list.map(\.title), ["劇本", "交片"])
    }

    // MARK: 重貼差異

    private func milestone(_ title: String, _ date: Date, done: Bool = false) -> Milestone {
        let m = Milestone(title: title, date: date)
        m.done = done
        return m
    }

    private func parsed(_ title: String, _ date: Date) -> ParsedMilestone {
        ParsedMilestone(title: title, date: date, hasTime: false, tentative: false, icon: "emoji:calendar", templateID: nil)
    }

    func testDiffSame() {
        let r = ScheduleDiff.diff(parsed: [parsed("劇本", d(12, 8))], existing: [milestone("劇本", d(12, 8))])
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r.first?.kind, .same)
    }

    func testDiffChangedDate() {
        let r = ScheduleDiff.diff(parsed: [parsed("劇本", d(12, 10))], existing: [milestone("劇本", d(12, 8))])
        XCTAssertEqual(r.first?.kind, .changed)
        XCTAssertEqual(r.first?.include, true)
    }

    func testDiffNewAndRemoved() {
        let r = ScheduleDiff.diff(parsed: [parsed("拍攝日", d(12, 15))], existing: [milestone("交片", d(12, 20))])
        XCTAssertEqual(r.filter { $0.kind == .new }.count, 1)
        let removed = r.filter { $0.kind == .removed }
        XCTAssertEqual(removed.count, 1)
        XCTAssertEqual(removed.first?.include, false)   // 舊的有、新的沒有：預設不套用
    }

    func testDiffRemovedSkipsDone() {
        let r = ScheduleDiff.diff(parsed: [], existing: [milestone("交片", d(12, 20), done: true)])
        XCTAssertTrue(r.isEmpty)
    }

    func testDiffMatchesContainedName() {
        // 「暫訂拍攝日」改成「拍攝日」：視為同一個，不是新增＋刪除
        let r = ScheduleDiff.diff(parsed: [parsed("拍攝日", d(12, 15))], existing: [milestone("暫訂拍攝日", d(12, 15))])
        XCTAssertEqual(r.count, 1)
        XCTAssertNotEqual(r.first?.kind, .new)
    }

    func testDiffExactNameWinsOverFuzzy() {
        let r = ScheduleDiff.diff(
            parsed: [parsed("拍攝日", d(12, 15)), parsed("暫訂拍攝日", d(12, 18))],
            existing: [milestone("暫訂拍攝日", d(12, 18)), milestone("拍攝日", d(12, 15))])
        XCTAssertEqual(r.filter { $0.kind == .same }.count, 2)
    }
}
