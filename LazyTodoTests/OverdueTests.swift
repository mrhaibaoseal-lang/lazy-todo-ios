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

extension OverdueTests {
    func testCollapsedShowsTop3OverdueAndAllDueToday() {
        let now = day(0, hour: 8)
        var ms = (1...8).map { Milestone(title: "逾\($0)", date: day(-$0)) }
        ms.append(Milestone(title: "今A", date: day(0, hour: 9)))
        ms.append(Milestone(title: "今B", date: day(0, hour: 15)))
        let c = OverdueList.visible(ms.shuffled(), expanded: false, now: now)
        XCTAssertEqual(c.shown.map(\.title), ["今A", "今B", "逾8"])
        XCTAssertEqual(c.hidden, 7)
        XCTAssertTrue(OverdueList.canCollapse(ms, now: now))
        let e = OverdueList.visible(ms, expanded: true, now: now)
        XCTAssertEqual(e.shown.count, 10)
        XCTAssertEqual(e.hidden, 0)
    }

    func testFewOverdueNothingHidden() {
        let now = day(0, hour: 8)
        let ms = [Milestone(title: "a", date: day(-1)), Milestone(title: "b", date: day(0))]
        let c = OverdueList.visible(ms, expanded: false, now: now)
        XCTAssertEqual(c.shown.map(\.title), ["b", "a"])
        XCTAssertEqual(c.hidden, 0)
        XCTAssertFalse(OverdueList.canCollapse(ms, now: now))
    }

    func testManyDueTodayAllShownOverdueHidden() {
        let now = day(0, hour: 8)
        var ms = (1...4).map { Milestone(title: "今\($0)", date: day(0, hour: 9 + $0)) }
        ms.append(Milestone(title: "逾", date: day(-2)))
        let c = OverdueList.visible(ms, expanded: false, now: now)
        XCTAssertEqual(c.shown.count, 4)
        XCTAssertEqual(c.hidden, 1)
    }
}
