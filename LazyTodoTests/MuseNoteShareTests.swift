import XCTest
import SwiftData
@testable import LazyTodo

/// 按需看整篇筆記：匯出成文字＋圖片（lazytodo_read_note）。
@MainActor
final class MuseNoteShareTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        let config = ModelConfiguration(schema: Persistence.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        container = try ModelContainer(for: Persistence.schema, configurations: [config])
    }

    func testDescribePlan() {
        var p = CameraPlan()
        p.items = [PlanItem(kind: "camera", x: 0.1, y: 0.9, rotation: 45, label: "主機"),
                   PlanItem(kind: "actor", x: 0.5, y: 0.5, label: "小明"),
                   PlanItem(kind: "light", x: 0.9, y: 0.5)]
        let lines = MuseNoteExport.describe(p)
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines[0].contains("攝影機「主機」：左下"))
        XCTAssertTrue(lines[0].contains("45°"))
        XCTAssertTrue(lines[1].contains("演員「小明」：正中間"))
        XCTAssertTrue(lines[2].contains("燈：右邊"))
        XCTAssertEqual(MuseNoteExport.describe(CameraPlan()), ["- （空白）"])
    }

    func testExportBlocksToMarkdownAndImages() async {
        let n = Note(text: "12/20 拍攝 分鏡")
        var frame = StoryFrame()
        frame.caption = "主角走進來"
        frame.shot = "遠景"
        frame.plan.items = [PlanItem(kind: "actor", x: 0.2, y: 0.5)]
        var sb = Block(.storyboard)
        sb.frames = [frame, StoryFrame()]
        var table = Block(.table)
        table.rows = [["鏡號", "內容"], ["1", "遠景"]]
        var todo = Block(.todo, text: "電池")
        todo.checked = true
        n.blocks = [Block(.h2, text: "第一場"), Block(.text, text: "白天 公園"), todo, table, sb]
        context.insert(n)

        let r = await MuseNoteExport.build(n, context: context)
        XCTAssertEqual(r.title, "12/20 拍攝 分鏡")
        XCTAssertTrue(r.markdown.contains("## 第一場"))
        XCTAssertTrue(r.markdown.contains("白天 公園"))
        XCTAssertTrue(r.markdown.contains("- [x] 電池"))
        XCTAssertTrue(r.markdown.contains("| 鏡號 | 內容 |"))
        XCTAssertTrue(r.markdown.contains("分鏡（2 格）"))
        XCTAssertTrue(r.markdown.contains("分鏡 1・遠景・主角走進來"))
        XCTAssertTrue(r.markdown.contains("演員：左邊"))
        // 分鏡兩格都畫成圖
        XCTAssertEqual(r.images.count, 2)
        XCTAssertEqual(r.images.map(\.n), [1, 2])
        XCTAssertTrue(r.markdown.contains("[圖 1]"))
        XCTAssertTrue(r.images.allSatisfy { $0.mime == "image/jpeg" && !$0.data.isEmpty })
        XCTAssertTrue(r.images.allSatisfy { $0.data.count < 5 * 1024 * 1024 })
    }

    func testBlockSummaryAndLock() {
        let n = Note(text: "機位")
        var plan = Block(.cameraPlan)
        plan.plan = CameraPlan()
        var sb = Block(.storyboard)
        sb.frames = [StoryFrame(), StoryFrame(), StoryFrame()]
        n.blocks = [plan, sb]
        XCTAssertEqual(n.museBlockSummary, "分鏡 3 格、機位圖 1 張")

        let id = UUID()
        XCTAssertFalse(MuseNoteShare.isLocked(id))
        MuseNoteShare.setLocked(id, true)
        XCTAssertTrue(MuseNoteShare.isLocked(id))
        MuseNoteShare.setLocked(id, false)
        XCTAssertFalse(MuseNoteShare.isLocked(id))
    }
}
