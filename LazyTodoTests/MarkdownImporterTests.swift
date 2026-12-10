import XCTest
@testable import LazyTodo

/// C2 MarkdownImporter／貼回分類、C3 提示詞代入。
final class MarkdownImporterTests: XCTestCase {
    private let cal = Calendar.current
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))! }

    func testParseBasics() {
        let md = """
        # 導演分析課 第 12 週
        ## 重點
        - **長鏡頭**的情緒累積
        1. 構圖
        - [ ] 看《花樣年華》
        - [x] 交上週心得
        > 老師說期末很重要
        ---
        | 鏡號 | 景別 |
        |---|---|
        | 1 | 遠景 |
        一般文字 [參考](https://example.com)
        """
        let b = MarkdownImporter.parse(md)
        XCTAssertEqual(b.map(\.type), [.h1, .h2, .bullet, .bullet, .todo, .todo, .callout, .divider, .table, .text])
        XCTAssertEqual(b[2].text, "長鏡頭的情緒累積")
        XCTAssertFalse(b[4].checked)
        XCTAssertTrue(b[5].checked)
        XCTAssertEqual(b[8].rows, [["鏡號", "景別"], ["1", "遠景"]])
        XCTAssertEqual(b[9].text, "一般文字 參考 https://example.com")
    }

    func testLooksLikeAIReply() {
        XCTAssertTrue(MarkdownImporter.looksLikeAIReply("## 重點\n- 一\n- 二"))
        XCTAssertFalse(MarkdownImporter.looksLikeAIReply("明天吃什麼"))
    }

    func testReplyPlanSplitsKinds() {
        let md = """
        ## 課堂重點
        - 景深的三個因素
        ## 作業／考試
        - 12/20 交分鏡表
        - 期中考 1/8
        ## 器材
        - Sony A7IV ×1
        - 麥克風（Rode）
        | 鏡號 | 景別 | 內容 |
        |---|---|---|
        | 1 | 中景 | 進門 |
        """
        let p = ReplyPlan.make(md, now: now)
        XCTAssertEqual(p.todos.map(\.title), ["12/20 交分鏡表", "期中考 1/8"])
        XCTAssertEqual(p.gear, ["Sony A7IV", "麥克風"])
        XCTAssertEqual(p.shotTables.count, 1)
        XCTAssertTrue(p.blocks.contains { $0.text == "景深的三個因素" })
        XCTAssertFalse(p.blocks.contains { $0.text.contains("Sony") }, "器材不放進一般內容")
    }

    func testGearModeTreatsListAsGear() {
        let p = ReplyPlan.make("以下是建議：\n- 腳架\n- 補光燈：小型 LED\n- 腳架", gearMode: true, now: now)
        XCTAssertEqual(p.gear, ["腳架", "補光燈"])
        XCTAssertEqual(p.blocks.map(\.text), ["以下是建議："])
    }

    func testPromptFill() {
        let body = "整理《{標題}》\n課名：{專案}\n日期：{日期}\n\n{內容}"
        let out = PromptFill.fill(body, values: ["標題": "第 12 週", "內容": "長鏡頭", "專案": "", "日期": "12/10"])
        XCTAssertEqual(out, "整理《第 12 週》\n日期：12/10\n\n長鏡頭", "空的「課名：」那行要拿掉")

        let noContent = PromptFill.fill("幫我摘要", values: ["內容": "一些文字"])
        XCTAssertEqual(noContent, "幫我摘要\n\n---\n一些文字")
        XCTAssertEqual(PromptFill.askFields("地點：{地點}，{人數} 人"), ["地點", "人數"])
    }

    func testBuiltinPromptsHaveContent() {
        XCTAssertEqual(PromptDefaults.specs.count, 5)
        XCTAssertTrue(PromptDefaults.specs.allSatisfy { $0.body.contains("{內容}") })
    }
}
