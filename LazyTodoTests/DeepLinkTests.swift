import XCTest
@testable import LazyTodo

/// lazytodo:// 連結解析：AI 寫入後給的「打開 App」連結、小工具與捷徑用的連結。
final class DeepLinkTests: XCTestCase {
    private func link(_ s: String) -> AppRouter.Link {
        AppRouter.link(for: URL(string: s)!)
    }

    func testInboxAndToday() {
        XCTAssertEqual(link("lazytodo://inbox"), .inbox)
        XCTAssertEqual(link("lazytodo://inbox/"), .inbox)
        XCTAssertEqual(link("LAZYTODO://INBOX"), .inbox)
        XCTAssertEqual(link("lazytodo://today"), .today)
    }

    func testInboxIgnoresExtraStuff() {
        // 連結只導航：多帶的路徑或參數（例如有人塞 token、動作）一律不理
        XCTAssertEqual(link("lazytodo://inbox?token=lta_abc&action=delete"), .inbox)
        XCTAssertEqual(link("lazytodo://inbox/confirm/all"), .inbox)
    }

    func testUnknownOrBrokenGoesHome() {
        XCTAssertEqual(link("lazytodo://"), .home)
        XCTAssertEqual(link("lazytodo://whatever"), .home)
        XCTAssertEqual(link("lazytodo://note/not-a-uuid"), .home)
        XCTAssertEqual(link("lazytodo:inbox"), .home)
        XCTAssertEqual(link("https://inbox"), .home)
    }

    func testExistingLinksStillWork() {
        XCTAssertEqual(link("lazytodo://quick"), .quick)
        XCTAssertEqual(link("lazytodo://todos"), .todos)
        XCTAssertEqual(link("lazytodo://class"), .classroom(camera: false))
        XCTAssertEqual(link("lazytodo://class/camera"), .classroom(camera: true))
        XCTAssertEqual(link("lazytodo://calendar"), .calendar(nil))
        XCTAssertEqual(link("lazytodo://calendar/2026-12-15"),
                       .calendar(Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 15))))
        let id = UUID()
        XCTAssertEqual(link("lazytodo://note/\(id.uuidString)"), .note(id))
    }
}
