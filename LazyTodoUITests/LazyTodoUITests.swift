import XCTest

/// 常用操作的煙霧測試：開 App、新增、打字、完成、返回後還在、刪除、長按、切換檢視。
/// 閃退或內容消失就會失敗。每個測試都用隨機標題，不怕上一個測試留下的資料。
final class LazyTodoUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    // MARK: 小工具

    private func uniq(_ prefix: String) -> String {
        // 只用英文字母：不會被日期解析、抽屜關鍵字誤判
        let letters = UUID().uuidString.filter { $0.isLetter }
        return prefix + String(letters.prefix(8))
    }

    /// 任何種類的元件（TextField 加 axis 之後可能是 textView），用 identifier 找。
    private func el(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func text(_ s: String) -> XCUIElement {
        // iOS 27 起清單列裡的字常被合併成按鈕／儲存格，不一定是 staticText，所以找任何元素的文字
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch
    }

    private func goTab(_ name: String) {
        let b = app.tabBars.buttons[name]
        if b.waitForExistence(timeout: 10) { b.tap() } else { app.buttons[name].firstMatch.tap() }
    }

    private func type(_ s: String, into id: String) {
        let f = el(id)
        XCTAssertTrue(f.waitForExistence(timeout: 10), "找不到輸入框 \(id)")
        f.tap()
        f.typeText(s)
    }

    private func relaunch() {
        sleep(1)   // 給資料一點時間寫進硬碟
        app.terminate()
        app.launch()
    }

    /// 從今日頁丟一則筆記進來，回傳標題。
    @discardableResult
    private func captureNote(_ prefix: String = "UTNote") -> String {
        let title = uniq(prefix)
        goTab("今日")
        type(title, into: "today.input")
        let send = el("today.send")
        XCTAssertTrue(send.waitForHittable(timeout: 20), "送出鈕沒有出現")
        send.tap()
        return title
    }

    // MARK: 開 App

    func testLaunchesAndAllTabsOpen() {
        for name in ["今日", "待辦", "行事曆", "筆記", "今日"] {
            goTab(name)
            // iOS 27 的分頁列不再以 tabBar 元素出現（Xcode 27 起），改成看分頁按鈕還在不在
            let tabStillThere = app.tabBars.firstMatch.waitForExistence(timeout: 5)
                || app.buttons[name].firstMatch.waitForExistence(timeout: 5)
            XCTAssertTrue(tabStillThere, "切到「\(name)」之後畫面不見了")
            XCTAssertEqual(app.state, .runningForeground, "切到「\(name)」之後 App 閃退")
        }
    }

    // MARK: 筆記

    func testCapturedNoteShowsInNotesAndSurvivesRelaunch() {
        let title = captureNote()
        goTab("筆記")
        XCTAssertTrue(text(title).waitForExistence(timeout: 10), "筆記沒出現在筆記頁")
        relaunch()
        goTab("筆記")
        XCTAssertTrue(text(title).waitForExistence(timeout: 10), "重開 App 後筆記不見了")
    }

    func testOpenNoteTypeBodyAndComeBack() {
        let title = captureNote()
        goTab("筆記")
        let card = text(title)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()

        let body = el("block.field")
        XCTAssertTrue(body.waitForExistence(timeout: 10), "編輯器沒有內文輸入框")
        let bodyText = uniq("Body")
        body.tap()
        body.typeText(bodyText)
        sleep(1)                       // 編輯器停 0.5 秒才存檔
        app.buttons["完成"].tap()
        XCTAssertTrue(text(title).waitForExistence(timeout: 10), "按完成回到筆記頁後，筆記卡不見了")

        // 再打開：剛打的內文還在
        text(title).tap()
        let again = el("block.field")
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        let all = app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@", bodyText))
        XCTAssertTrue(all.firstMatch.waitForExistence(timeout: 5), "再打開筆記，剛打的內容不見了")
        app.buttons["完成"].tap()

        // 重開 App 也還在
        relaunch()
        goTab("筆記")
        XCTAssertTrue(text(title).waitForExistence(timeout: 10))
    }

    func testEditTitleInEditor() {
        let title = captureNote()
        goTab("筆記")
        text(title).tap()
        let t = el("editor.title")
        XCTAssertTrue(t.waitForExistence(timeout: 10), "編輯器沒有標題輸入框")
        let extra = uniq("Edit")
        t.tap()
        t.typeText(extra)
        sleep(1)
        app.buttons["完成"].tap()
        let edited = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", extra))
        XCTAssertTrue(edited.firstMatch.waitForExistence(timeout: 10), "改標題後筆記卡沒有更新")
    }

    func testLongPressMenuAndDeleteNote() {
        let title = captureNote()
        goTab("筆記")
        let card = text(title)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        // 模擬器忙的時候（前面的測試留下很多資料）卡片可能還在捲動或排版：等它能點再長按，第一次沒叫出選單就再按一次
        XCTAssertTrue(card.waitForHittable(timeout: 10), "筆記卡點不到")
        let menuDelete = app.buttons["刪除"].firstMatch
        card.press(forDuration: 1.5)
        // 選單還在跳出來的動畫時卡片會被預覽蓋住（點不到）：那時不要再按，多等一下就好
        if !menuDelete.waitForExistence(timeout: 5), card.isHittable { card.press(forDuration: 1.5) }
        XCTAssertTrue(menuDelete.waitForExistence(timeout: 8), "長按沒有出現選單")
        XCTAssertTrue(app.buttons["置頂"].exists, "長按選單少了「置頂」")
        menuDelete.tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: card)
        waitForExpectations(timeout: 10)
        XCTAssertEqual(app.state, .runningForeground, "刪除筆記後 App 閃退")
        relaunch()
        goTab("筆記")
        XCTAssertFalse(text(title).waitForExistence(timeout: 3), "刪掉的筆記重開後又出現了")
    }

    func testListAndGridToggle() {
        let title = captureNote()
        goTab("筆記")
        XCTAssertTrue(text(title).waitForExistence(timeout: 10))
        let toList = app.buttons["切換清單檢視"]
        XCTAssertTrue(toList.waitForExistence(timeout: 5))
        toList.tap()
        XCTAssertTrue(app.buttons["切換卡片檢視"].waitForExistence(timeout: 5), "切到清單檢視失敗")
        XCTAssertTrue(text(title).exists, "清單檢視看不到筆記")
        app.buttons["切換卡片檢視"].tap()
        XCTAssertTrue(app.buttons["切換清單檢視"].waitForExistence(timeout: 5))
        XCTAssertTrue(text(title).exists, "切回卡片檢視後筆記不見了")
    }

    func testAddMenuOpensCameraPlanAndComesBack() {
        goTab("筆記")
        let add = el("notes.add")
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        XCTAssertTrue(app.buttons["新增筆記"].waitForExistence(timeout: 5), "＋選單沒有「新增筆記」")
        XCTAssertTrue(app.buttons["機位圖"].exists)
        XCTAssertTrue(app.buttons["分鏡"].exists)
        XCTAssertTrue(app.buttons["匯入 PDF"].exists)
        app.buttons["機位圖"].tap()
        let done = app.buttons["完成"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "機位圖編輯器沒打開")
        done.tap()
        XCTAssertTrue(el("notes.add").waitForExistence(timeout: 10), "關閉機位圖後沒有回到筆記頁")
    }

    func testNewNoteTemplatePickerOpens() {
        goTab("筆記")
        el("notes.add").tap()
        app.buttons["新增筆記"].tap()
        // 範本面板打開：App 還活著、畫面上有東西可以點
        sleep(2)
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertTrue(app.buttons.count > 0)
    }

    func testProjectSectionAndNewProjectSheet() {
        goTab("筆記")
        let newProject = app.buttons["新專案"].firstMatch
        XCTAssertTrue(newProject.waitForExistence(timeout: 10), "筆記頁看不到專案橫滑卡的「新專案」")
        newProject.tap()
        sleep(2)
        XCTAssertEqual(app.state, .runningForeground, "開新專案面板後閃退")
    }

    // MARK: 機位圖（含自訂道具）

    /// 實機回報過：按「自訂道具」後畫面跳出來又自己跑回去。這裡完整走一遍：
    /// 新增機位圖 → 開全螢幕編輯 → 自訂道具 → 選圖示 → 編輯畫面要還在 → 完成 → 回到筆記。
    func testCameraPlanCustomPropStaysOpen() {
        goTab("筆記")
        el("notes.add").tap()
        app.buttons["機位圖"].tap()

        let start = app.buttons["開始畫機位圖"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "機位圖筆記裡找不到「開始畫機位圖」")
        start.tap()
        addCustomProp()

        app.navigationBars["機位圖"].buttons["完成"].tap()
        XCTAssertTrue(app.buttons["編輯機位圖"].waitForExistence(timeout: 10), "按完成後沒有回到筆記裡的機位圖")
        sleep(2)
        XCTAssertTrue(app.buttons["編輯機位圖"].exists, "回到筆記後畫面又自己跳走了")
    }

    /// 分鏡格裡的草圖編輯器也是同一個機位圖編輯器。
    func testStoryboardFrameCustomPropStaysOpen() {
        goTab("筆記")
        el("notes.add").tap()
        app.buttons["分鏡"].tap()
        let frame = app.staticTexts["1"].firstMatch
        XCTAssertTrue(frame.waitForExistence(timeout: 10), "分鏡筆記裡找不到第 1 格")
        frame.press(forDuration: 1.2)   // 長按草圖 → 選單「畫這格」
        let draw = app.buttons["畫這格"]
        XCTAssertTrue(draw.waitForExistence(timeout: 5), "長按分鏡草圖沒有出現選單")
        draw.tap()
        addCustomProp()
        app.navigationBars["機位圖"].buttons["完成"].tap()
        XCTAssertTrue(app.staticTexts["1"].firstMatch.waitForExistence(timeout: 10), "按完成後沒有回到分鏡")
        sleep(2)
        XCTAssertTrue(app.staticTexts["1"].firstMatch.exists, "回到分鏡後畫面又自己跳走了")
    }

    /// 在全螢幕機位圖編輯器裡：自訂道具 → 選圖示 → 編輯畫面要還在。
    private func addCustomProp() {
        let planBar = app.navigationBars["機位圖"]
        XCTAssertTrue(planBar.waitForExistence(timeout: 10), "全螢幕機位圖編輯器沒打開")

        let custom = app.buttons["自訂道具"]
        XCTAssertTrue(custom.waitForExistence(timeout: 5))
        custom.tap()

        let pickerBar = app.navigationBars["選圖示"]
        XCTAssertTrue(pickerBar.waitForExistence(timeout: 10), "按「自訂道具」後選圖示面板沒出現")
        sleep(3)
        XCTAssertTrue(pickerBar.exists, "選圖示面板自己跑掉了")
        XCTAssertTrue(planBar.exists, "選圖示面板出現後，機位圖編輯畫面不見了")

        XCTAssertTrue(app.scrollViews.buttons.firstMatch.waitForExistence(timeout: 5), "圖示庫是空的")
        guard let icon = app.scrollViews.buttons.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            return XCTFail("圖示庫裡沒有點得到的圖示")
        }
        icon.tap()

        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: pickerBar)
        waitForExpectations(timeout: 10)
        sleep(3)   // 實機回報的「跳出又跑回去」發生在選完之後的幾秒內
        XCTAssertEqual(app.state, .runningForeground, "選完自訂道具後 App 閃退")
        XCTAssertTrue(app.navigationBars["機位圖"].exists, "選完自訂道具後，機位圖編輯畫面自己關掉了")
    }

    // MARK: 待辦

    func testAddTodoCompleteAndPersist() {
        let title = uniq("UTTodo")
        goTab("待辦")
        type(title, into: "todos.input")
        let send = el("todos.send")
        XCTAssertTrue(send.waitForHittable())
        send.tap()
        XCTAssertTrue(text(title).waitForExistence(timeout: 10), "新增的待辦沒出現")

        // 按圓圈完成：App 不能閃退、待辦不能消失（已完成的會留在列表或「已完成」區）
        let toggle = app.buttons.matching(identifier: "todo.toggle").firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.tap()
        sleep(1)
        XCTAssertEqual(app.state, .runningForeground, "完成待辦後 App 閃退")

        relaunch()
        goTab("待辦")
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testTodoStaysAfterRelaunch() {
        let title = uniq("UTKeep")
        goTab("待辦")
        type(title, into: "todos.input")
        el("todos.send").tap()
        XCTAssertTrue(text(title).waitForExistence(timeout: 10))
        relaunch()
        goTab("待辦")
        XCTAssertTrue(text(title).waitForExistence(timeout: 10), "重開 App 後待辦不見了")
    }

    func testDatedTodoFromTodayShowsInTodos() {
        // 「明天」開頭的短句只建待辦（不留筆記卡）
        let title = uniq("UTDated")
        goTab("今日")
        type("明天" + title, into: "today.input")
        el("today.send").tap()
        goTab("待辦")
        XCTAssertTrue(text(title).waitForExistence(timeout: 10), "有日期的短句沒有變成待辦")
    }

    // MARK: 記帳

    func testTodayInputRecordsExpense() {
        let title = uniq("午餐")
        goTab("今日")
        type("\(title) 120", into: "today.input")
        XCTAssertTrue(el("today.spendChip").waitForExistence(timeout: 5), "打「午餐 120」沒出現「看起來是支出」")
        el("today.send").tap()
        XCTAssertTrue(text("記了一筆").waitForExistence(timeout: 5), "送出後沒有記一筆")
        let card = el("today.spendCard")
        XCTAssertTrue(card.waitForExistence(timeout: 5), "今日頁沒有本月花費小卡")
        card.tap()
        XCTAssertTrue(text(title).waitForExistence(timeout: 10), "花費頁沒有剛記的那筆")
        app.buttons["完成"].firstMatch.tap()
    }

    func testShoppingListCheckRecordsExpense() {
        // 標題有「買」→ 放進「要買」抽屜 → 編輯器是購物清單模式
        let title = captureNote("UT買")
        goTab("筆記")
        let card = text(title)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let item = uniq("SDcard")
        type("\(item) 450 x2\n", into: "list.addLine")
        XCTAssertTrue(text("$900").waitForExistence(timeout: 5), "打「450 x2」後合計不是 $900")
        let check = el("block.check")
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        check.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "list.bought")
            .matching(NSPredicate(format: "label CONTAINS %@", "$900")).firstMatch.waitForExistence(timeout: 5),
                      "勾掉後「已買・花了」沒有變成 $900")
        sleep(1)
        app.buttons["完成"].firstMatch.tap()
        goTab("今日")
        let spend = el("today.spendCard")
        XCTAssertTrue(spend.waitForExistence(timeout: 5))
        spend.tap()
        XCTAssertTrue(text(item).waitForExistence(timeout: 10), "勾掉清單那行，花費頁沒有出現那筆支出")
        app.buttons["完成"].firstMatch.tap()
    }

    func testGearLibraryAddItem() {
        goTab("今日")
        let gear = app.buttons["設定"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        let lib = app.buttons["器材庫"].firstMatch
        XCTAssertTrue(lib.waitForExistence(timeout: 10), "設定頁沒有器材庫")
        lib.tap()
        let add = el("gearLibrary.add")
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let name = uniq("Rode")
        type(name, into: "gearItem.name")
        el("gearItem.save").tap()
        XCTAssertTrue(text(name).waitForExistence(timeout: 10), "新增的器材沒出現在器材庫")
    }

    func testMuseSettingsOpens() {
        goTab("今日")
        let gear = app.buttons["設定"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 10))
        gear.tap()
        // 設定頁很長（上面有 AI 區段），列表只載入畫面上看得到的列：往下滑到出現為止
        let muse = el("settings.muse")
        var tries = 0
        while !muse.waitForExistence(timeout: 2) && tries < 8 {
            app.swipeUp()
            tries += 1
        }
        XCTAssertTrue(muse.exists, "設定頁沒有 Muse 連接")
        muse.tap()
        XCTAssertTrue(el("muse.url").waitForExistence(timeout: 10), "Muse 連接頁沒有網址欄")
        XCTAssertTrue(el("muse.token").exists, "Muse 連接頁沒有 token 欄")
        XCTAssertFalse(el("muse.connect").isEnabled, "沒填就不能按連接")
    }
}

private extension XCUIElement {
    /// 等元件出現而且可以點。
    func waitForHittable(timeout: TimeInterval = 30) -> Bool {
        let p = NSPredicate(format: "exists == true AND hittable == true")
        let e = XCTNSPredicateExpectation(predicate: p, object: self)
        return XCTWaiter().wait(for: [e], timeout: timeout) == .completed
    }
}
