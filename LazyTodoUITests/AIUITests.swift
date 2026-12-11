import XCTest

/// AI 功能的介面測試：模擬器沒有 Apple 模型，用假引擎（LAZYTODO_FAKE_AI=1，照逗號拆句）。
final class AIUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["LAZYTODO_FAKE_AI"] = "1"
        app.launch()
    }

    private func el(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func text(_ s: String) -> XCUIElement {
        // iOS 27 起清單列裡的字常被合併成按鈕／儲存格，不一定是 staticText，所以找任何元素的文字
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }

    private func letters() -> String {
        String(UUID().uuidString.filter { $0.isLetter }.prefix(6))
    }

    /// 一句話有三件事 → 確認卡 → 全部存起來 → 待辦頁看得到。
    func testSmartSplitCard() {
        let tab = app.tabBars.buttons["今日"]
        if tab.waitForExistence(timeout: 10) { tab.tap() }
        let id = letters()
        let f = el("today.input")
        XCTAssertTrue(f.waitForExistence(timeout: 15))
        f.tap()
        f.typeText("明天交報告\(id)，午餐 120，買電池\(id)")
        el("today.send").tap()
        let save = el("split.saveAll")
        XCTAssertTrue(save.waitForExistence(timeout: 30), "沒有出現 AI 拆解確認卡")
        XCTAssertTrue(text("交報告\(id)").exists, "確認卡少了待辦")
        save.tap()
        XCTAssertTrue(text("存了").waitForExistence(timeout: 15), "存完沒有提示")

        // iOS 27 的分頁列不再是 tabBar 元素，找不到就直接找分頁按鈕
        let todos = app.tabBars.buttons["待辦"]
        if todos.waitForExistence(timeout: 5) { todos.tap() } else { app.buttons["待辦"].firstMatch.tap() }
        XCTAssertTrue(text("買電池\(id)").waitForExistence(timeout: 30), "拆出來的待辦沒有出現在待辦頁")
    }

    func testSettingsShowsAISection() {
        let tab = app.tabBars.buttons["今日"]
        if tab.waitForExistence(timeout: 10) { tab.tap() }
        let gear = app.buttons["設定"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        let status = el("settings.aiStatus")
        for _ in 0..<4 where !status.exists { app.swipeUp() }
        XCTAssertTrue(status.waitForExistence(timeout: 10), "設定頁沒有 AI 區段")
    }

    /// B7：搜「調光」找不到字面相同的，但 AI（假引擎）擴充出 LUT → 「可能也是」列出那則筆記。
    func testSemanticSearchSection() {
        let tab = app.tabBars.buttons["今日"]
        if tab.waitForExistence(timeout: 10) { tab.tap() }
        let id = "LUT" + letters()
        let f = el("today.input")
        XCTAssertTrue(f.waitForExistence(timeout: 15))
        f.tap()
        f.typeText(id)
        el("today.send").tap()
        XCTAssertTrue(text("已存進").waitForExistence(timeout: 15))

        app.buttons["搜尋全部"].firstMatch.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("調光")
        XCTAssertTrue(text("可能也是").waitForExistence(timeout: 20), "沒有出現「可能也是・AI 找到」")
        XCTAssertTrue(text(id).waitForExistence(timeout: 10), "AI 找到區沒有那則筆記")
    }

    /// C3：設定 → AI → 提示詞庫，內建提示詞都在。
    func testPromptLibraryHasBuiltins() {
        let tab = app.tabBars.buttons["今日"]
        if tab.waitForExistence(timeout: 10) { tab.tap() }
        app.buttons["設定"].firstMatch.tap()
        let link = el("settings.prompts")
        for _ in 0..<5 where !link.exists { app.swipeUp() }
        XCTAssertTrue(link.waitForExistence(timeout: 10), "設定頁沒有提示詞庫")
        link.tap()
        XCTAssertTrue(text("整理成課堂筆記").waitForExistence(timeout: 10), "內建提示詞沒有出現")
        XCTAssertTrue(text("劇本拆鏡頭表").exists)
    }
}
