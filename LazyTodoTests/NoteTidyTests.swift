import XCTest
@testable import LazyTodo

/// B2 筆記整理（假引擎＋規則備援）、B6 回顧週次計算。
final class NoteTidyTests: XCTestCase {
    private let cal = Calendar.current
    private func day(_ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }

    func testRuleTodosOnlyDatedSentences() {
        let text = "上課講了構圖。12/20 交分鏡表！記得帶硬碟。下週五下午3點小組開會"
        let r = NoteTidy.ruleTodos(text, now: day(10))
        XCTAssertEqual(r.todos.map(\.title), ["12/20 交分鏡表", "下週五下午3點小組開會"])
        XCTAssertFalse(r.byAI)
    }

    func testSummaryOfLongNoteIsMergedToThreeLines() async throws {
        let line = String(repeating: "重點", count: 50)
        let text = Array(repeating: line, count: 40).joined(separator: "\n")
        let r = try await NoteTidy.run(text, mode: .summary, engine: FakeAIEngine())
        XCTAssertEqual(r.lines.count, 3)
    }

    func testBlockKeepsTodosAsChildren() {
        let r = TidyResult(mode: .todos, todos: [TidyTodo(title: "交分鏡表", when: "12/20"), TidyTodo(title: "交分鏡表", when: nil)])
        let b = NoteTidy.block(TidyResult(mode: .todos, todos: NoteTidy.dedupe(r.todos)))
        XCTAssertEqual(b.type, .aiSummary)
        XCTAssertEqual(b.children.count, 1)
        XCTAssertEqual(b.children[0].url, "12/20")
        XCTAssertNotEqual(b.children[0].type, .todo, "不能是清單行，否則會被購物清單當成要買的")

        let bullets = NoteTidy.block(TidyResult(mode: .bullets, lines: ["一", "二"]))
        XCTAssertEqual(bullets.body, "• 一\n• 二")
        XCTAssertTrue([bullets].plainText.contains("• 一"))
    }

    func testReviewWeek() {
        // 2026-12-13 是週日、12-14 週一、12-16 週三
        XCTAssertEqual(WeeklyReview.reviewWeek(now: day(13)).map { cal.component(.day, from: $0) }, 7)
        XCTAssertEqual(WeeklyReview.reviewWeek(now: day(14)).map { cal.component(.day, from: $0) }, 7)
        XCTAssertNil(WeeklyReview.reviewWeek(now: day(16)))
    }

    func testReviewDismissAndSeen() {
        let d = UserDefaults(suiteName: "test.review.\(UUID().uuidString)")!
        XCTAssertNotNil(WeeklyReview.shouldShow(now: day(13), defaults: d))
        WeeklyReview.markSeen(WeeklyReview.reviewWeek(now: day(13))!, now: day(13), defaults: d)
        XCTAssertNil(WeeklyReview.shouldShow(now: day(14), defaults: d), "週日看過，週一不再出現")
        let d2 = UserDefaults(suiteName: "test.review.\(UUID().uuidString)")!
        XCTAssertNotNil(WeeklyReview.shouldShow(now: day(14), defaults: d2), "週日沒看過，週一出現")
        WeeklyReview.dismiss(WeeklyReview.reviewWeek(now: day(14))!, defaults: d2)
        XCTAssertNil(WeeklyReview.shouldShow(now: day(14), defaults: d2))
    }

    func testFakeExpandQuery() async throws {
        let terms = try await FakeAIEngine().expandQuery("調光技巧")
        XCTAssertTrue(terms.contains("LUT"))
    }
}
