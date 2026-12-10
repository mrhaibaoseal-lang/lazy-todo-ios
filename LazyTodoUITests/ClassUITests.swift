import XCTest

/// 課堂模式：今日頁「上課」打開選課畫面（模擬器不真的錄音：麥克風權限會跳系統視窗）。
final class ClassUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    private func el(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    func testClassButtonOpensStartForm() {
        let tab = app.tabBars.buttons["今日"]
        if tab.waitForExistence(timeout: 10) { tab.tap() }
        let btn = el("today.class")
        XCTAssertTrue(btn.waitForExistence(timeout: 15), "今日頁沒有「上課」按鈕")
        btn.tap()
        XCTAssertTrue(el("class.start").waitForExistence(timeout: 15), "沒有出現開始上課的畫面")
        XCTAssertTrue(el("class.newCourse").exists, "沒有輸入課名的地方")
        el("class.close").tap()
        XCTAssertTrue(btn.waitForExistence(timeout: 15), "關掉後沒有回到今日頁")
    }
}
