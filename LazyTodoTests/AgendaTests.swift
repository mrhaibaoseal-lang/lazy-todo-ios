import XCTest
@testable import LazyTodo

/// 小工具「本週＋本月」的日期計算（週一開頭）。
final class AgendaTests: XCTestCase {
    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d))!
    }

    func testWeekStartsMonday() {
        let w = DayAgenda.week(containing: day(2026, 12, 11))   // 週五
        XCTAssertEqual(w.count, 7)
        XCTAssertEqual(w.first, day(2026, 12, 7))
        XCTAssertEqual(w.last, day(2026, 12, 13))
        // 週日屬於前面那週
        XCTAssertEqual(DayAgenda.week(containing: day(2026, 12, 13)).first, day(2026, 12, 7))
    }

    func testMonthGrid() {
        let g = DayAgenda.monthGrid(containing: day(2026, 12, 11))
        XCTAssertEqual(g.count, 35)                       // 11/30（週一）到 1/3（週日）
        XCTAssertEqual(g.first, day(2026, 11, 30))
        XCTAssertEqual(g.last, day(2027, 1, 3))
        let six = DayAgenda.monthGrid(containing: day(2026, 3, 1))   // 3/1 是週日 → 6 排
        XCTAssertEqual(six.count, 42)
    }

    func testParseDayLink() {
        XCTAssertEqual(AppRouter.parseDay("2026-12-15"), day(2026, 12, 15))
        XCTAssertNil(AppRouter.parseDay("abc"))
    }
}
