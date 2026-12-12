import XCTest
@testable import LazyTodo

/// 里程碑逾期提醒：逾期天數、今天到期、已完成、專案關掉提醒。
final class OverdueTests: XCTestCase {
    private let cal = Calendar.current
    private func day(_ offset: Int, hour: Int = 10) -> Date {
        let base = cal.date(bySettingHour: hour, minute: 0, second: 0, of: Date())!
        return cal.date(byAdding: .day, value: offset, to: base)!
    }

    func testOverdueDays() {
        let now = day(0, hour: 8)
        XCTAssertEqual(Milestone(title: "a", date: day(-3, hour: 23)).overdueDays(now: now), 3)
        XCTAssertEqual(Milestone(title: "b", date: day(0, hour: 22)).overdueDays(now: now), 0)   // 今天到期
        XCTAssertNil(Milestone(title: "c", date: day(1)).overdueDays(now: now))
        let done = Milestone(title: "d", date: day(-2))
        done.done = true
        XCTAssertNil(done.overdueDays(now: now))
    }

    func testProjectDefaultsOnAndMute() {
        let p = Project(name: "打工")
        XCTAssertTrue(p.overdueAlert)
        p.overdueAlert = false
        XCTAssertTrue(p.overdueMuted)
        XCTAssertTrue(p.dueMilestones().isEmpty)
    }
}
