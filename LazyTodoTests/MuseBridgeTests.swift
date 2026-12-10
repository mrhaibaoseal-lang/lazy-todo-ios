import XCTest
import SwiftData
@testable import LazyTodo

@MainActor
final class MuseBridgeTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        let config = ModelConfiguration(schema: Persistence.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        container = try ModelContainer(for: Persistence.schema, configurations: [config])
    }

    private func item(_ json: String) throws -> MuseInboxItem {
        try JSONDecoder().decode(MuseInboxItem.self, from: Data(json.utf8))
    }

    // MARK: 解析

    func testDecodeWorkerResponse() throws {
        let json = """
        {"items":[{"list":"學校","due":"2026-12-20","id":"a","kind":"todo","title":"交報告","source":"muse","createdAt":1,"futureField":true},
                  {"items":["A7IV","三腳架"],"id":"b","kind":"checklist","title":"器材","source":"muse","createdAt":2},
                  {"milestones":[{"title":"開拍","date":"2027-01-10"}],"projectKind":"film","id":"c","kind":"project","title":"畢製","source":"muse","createdAt":3},
                  {"amount":120,"category":"food","id":"d","kind":"expense","title":"午餐","source":"muse","createdAt":4}]}
        """
        let r = try JSONDecoder().decode(MuseInboxResponse.self, from: Data(json.utf8))
        XCTAssertEqual(r.items.count, 4)
        XCTAssertEqual(r.items[0].list, "學校")
        XCTAssertEqual(r.items[1].items ?? [], ["A7IV", "三腳架"])
        XCTAssertEqual(r.items[2].milestones?.first?.date, "2027-01-10")
        XCTAssertEqual(r.items[3].amount, 120)
    }

    func testMuseDate() {
        let cal = Calendar.current
        let d = MuseDate.parse("2026-12-20")!
        XCTAssertFalse(d.hasTime)
        XCTAssertEqual(cal.component(.year, from: d.date), 2026)
        XCTAssertEqual(cal.component(.month, from: d.date), 12)
        XCTAssertEqual(cal.component(.day, from: d.date), 20)
        XCTAssertEqual(cal.component(.hour, from: d.date), 0)
        let t = MuseDate.parse("2026-12-20T09:30")!
        XCTAssertTrue(t.hasTime)
        XCTAssertEqual(cal.component(.hour, from: t.date), 9)
        XCTAssertEqual(cal.component(.minute, from: t.date), 30)
        XCTAssertNil(MuseDate.parse("12/20"))
        XCTAssertNil(MuseDate.parse(nil))
        XCTAssertEqual(MuseDate.format(t.date, hasTime: true), "2026-12-20T09:30")
        XCTAssertEqual(MuseDate.format(d.date, hasTime: false), "2026-12-20")
    }

    func testMarkdownBlocks() {
        let bs = MarkdownBlocks.parse("""
        # 導演分析課 第12週
        ## 重點
        - 長鏡頭的意義
        - [ ] 讀第五章
        - [x] 交心得
        > 期中要交分鏡
        ---
        | 週次 | 作業 |
        |---|---|
        | 13 | 分鏡 |
        一般文字
        """)
        XCTAssertEqual(bs.map(\.type), [.h1, .h2, .bullet, .todo, .todo, .callout, .divider, .table, .text])
        XCTAssertEqual(bs[0].text, "導演分析課 第12週")
        XCTAssertEqual(bs[3].text, "讀第五章")
        XCTAssertFalse(bs[3].checked)
        XCTAssertTrue(bs[4].checked)
        XCTAssertEqual(bs[5].text, "期中要交分鏡")
        XCTAssertEqual(bs[7].rows, [["週次", "作業"], ["13", "分鏡"]])
    }

    func testChecklistLineWithPrice() {
        let b = MarkdownBlocks.checklistLine("SD卡 64G 450 x2")
        XCTAssertEqual(b.type, .todo)
        XCTAssertEqual(b.text, "SD卡 64G")
        XCTAssertEqual(b.price, 450)
        XCTAssertEqual(b.qty, 2)
        let plain = MarkdownBlocks.checklistLine("三腳架")
        XCTAssertEqual(plain.text, "三腳架")
        XCTAssertNil(plain.price)
    }

    func testNormalizeURL() {
        XCTAssertEqual(MuseSync.normalize("lazytodo-muse.abc.workers.dev/setup"), "https://lazytodo-muse.abc.workers.dev")
        XCTAssertEqual(MuseSync.normalize(" https://lazytodo-muse.abc.workers.dev/mcp "), "https://lazytodo-muse.abc.workers.dev")
        XCTAssertNil(MuseSync.normalize("abc"))
        XCTAssertNil(MuseSync.normalize(""))
    }

    // MARK: 套用

    func testApplyTodoCreatesListAndDate() throws {
        let o = MuseApply.apply(try item(#"{"id":"1","kind":"todo","title":"交導演分析報告","due":"2026-12-20T23:59","list":"期末","subtasks":["寫大綱"],"repeat":"weekly:1,3","flagged":true,"body":"要印出來"}"#), in: context)
        XCTAssertEqual(o?.kind, "todo")
        let t = try XCTUnwrap(try context.fetch(FetchDescriptor<TodoItem>()).first)
        XCTAssertEqual(t.title, "交導演分析報告")
        XCTAssertTrue(t.hasTime)
        XCTAssertEqual(t.list?.name, "期末")
        XCTAssertEqual(t.subtasks.map(\.title), ["寫大綱"])
        XCTAssertTrue(t.rule.isRepeating)
        XCTAssertTrue(t.isFlagged)
        XCTAssertEqual(t.notes, "要印出來")
    }

    func testApplyTodoReusesExistingList() throws {
        context.insert(TodoList(name: "學校"))
        MuseApply.apply(try item(#"{"id":"1","kind":"todo","title":"a","list":"學校"}"#), in: context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<TodoList>()).count, 1)
    }

    func testApplyNoteWithDrawerDueAndChecklist() throws {
        context.insert(Drawer(name: "拍片"))
        MuseApply.apply(try item(#"{"id":"1","kind":"checklist","title":"外拍器材","drawer":"拍片","items":["A7IV","- [x] 電池"],"due":"2026-12-24"}"#), in: context)
        try context.save()
        let n = try XCTUnwrap(try context.fetch(FetchDescriptor<Note>()).first)
        XCTAssertEqual(n.headline, "外拍器材")
        XCTAssertEqual(n.drawer?.name, "拍片")
        XCTAssertEqual(n.blocks.map(\.type), [.todo, .todo])
        XCTAssertEqual(n.blocks[1].text, "電池")
        XCTAssertTrue(n.blocks[1].checked)
        XCTAssertNotNil(n.dueDate)
        let todos = try context.fetch(FetchDescriptor<TodoItem>())
        XCTAssertEqual(todos.first?.sourceNoteID, n.id)
    }

    func testApplyProjectWithMilestones() throws {
        MuseApply.apply(try item(#"{"id":"1","kind":"project","title":"畢製","projectKind":"film","deadline":"2027-03-01","milestones":[{"title":"開拍","date":"2027-01-10"},{"title":"剪輯","date":"2027-02-01","tentative":true},{"title":"壞的","date":"nope"}]}"#), in: context)
        try context.save()
        let p = try XCTUnwrap(try context.fetch(FetchDescriptor<Project>()).first)
        XCTAssertEqual(p.kind, .film)
        XCTAssertNotNil(p.deadline)
        XCTAssertEqual(p.sortedMilestones.map(\.title), ["開拍", "剪輯"])
        XCTAssertTrue(p.sortedMilestones[1].tentative)
    }

    func testApplyExpenseAndTemplate() throws {
        MuseApply.apply(try item(#"{"id":"1","kind":"expense","title":"午餐","amount":120,"category":"food"}"#), in: context)
        let e = try XCTUnwrap(try context.fetch(FetchDescriptor<Expense>()).first)
        XCTAssertEqual(e.amount, 120)
        XCTAssertEqual(e.categoryKey, "food")
        XCTAssertNil(MuseApply.apply(try item(#"{"id":"2","kind":"expense","title":"沒金額"}"#), in: context))

        MuseApply.apply(try item(##"{"id":"3","kind":"template","title":"課堂筆記","body":"# 課名\n- [x] 重點"}"##), in: context)
        let t = try XCTUnwrap(try context.fetch(FetchDescriptor<UserTemplate>()).first)
        XCTAssertEqual(t.name, "課堂筆記")
        XCTAssertFalse(t.blocks.contains { $0.checked }, "範本的勾選要清掉")
    }

    func testUnknownKindIsSkipped() throws {
        XCTAssertNil(MuseApply.apply(try item(#"{"id":"1","kind":"whiteboard","title":"x"}"#), in: context))
    }

    func testSnapshotIncludesOpenTodosAndNames() throws {
        context.insert(TodoList(name: "學校"))
        let done = TodoItem(title: "已完成")
        done.isDone = true
        context.insert(done)
        context.insert(TodoItem(title: "還沒做"))
        context.insert(Note(text: "標題\n內文"))
        try context.save()
        let s = MuseSnapshot.build(context)
        XCTAssertEqual(s.todos.map(\.title), ["還沒做"])
        XCTAssertFalse(s.todos[0].id.isEmpty)
        XCTAssertEqual(s.lists, ["學校"])
        XCTAssertEqual(s.notes.first?.title, "標題")
        XCTAssertEqual(s.notes.first?.excerpt, "內文")
        XCTAssertFalse(s.templates.isEmpty)
        XCTAssertNoThrow(try JSONEncoder().encode(s))
    }

    // MARK: 修改動作

    private func action(_ json: String) throws -> MuseInboxItem { try item(json) }

    func testActionCompleteAndEditTodo() throws {
        let t = TodoItem(title: "交報告", dueDate: Date())
        let l = TodoList(name: "學校")
        context.insert(t); context.insert(l)
        try context.save()
        let id = t.id.uuidString
        XCTAssertNotNil(MuseApply.apply(try action(#"{"id":"x1","kind":"action","action":"todo_edit","targetId":"\#(id)","title":"交期末報告","due":"","list":"學校","flagged":true,"label":"修改待辦"}"#), in: context))
        XCTAssertEqual(t.title, "交期末報告")
        XCTAssertNil(t.dueDate)
        XCTAssertEqual(t.list?.name, "學校")
        XCTAssertTrue(t.isFlagged)
        MuseApply.apply(try action(#"{"id":"x2","kind":"action","action":"todo_complete","targetId":"\#(id)","title":""}"#), in: context)
        XCTAssertTrue(t.isDone)
    }

    func testActionUnknownTargetIsSkipped() throws {
        XCTAssertNil(MuseApply.apply(try action(#"{"id":"x","kind":"action","action":"todo_complete","targetId":"\#(UUID().uuidString)","title":""}"#), in: context))
        XCTAssertNil(MuseApply.apply(try action(#"{"id":"x","kind":"action","action":"todo_complete","targetId":"not-a-uuid","title":""}"#), in: context))
    }

    func testActionAppendAndEditNote() throws {
        let n = Note(text: "課堂筆記\n第一段")
        context.insert(n)
        try context.save()
        let id = n.id.uuidString
        MuseApply.apply(try action(###"{"id":"a","kind":"action","action":"note_append","targetId":"\###(id)","title":"","body":"## 補充\n- [ ] 讀第五章"}"###), in: context)
        XCTAssertEqual(n.blocks.map(\.type), [.text, .h2, .todo])
        XCTAssertEqual(n.headline, "課堂筆記")
        MuseApply.apply(try action(#"{"id":"b","kind":"action","action":"note_edit","targetId":"\#(id)","title":"導演分析課","pinned":true}"#), in: context)
        XCTAssertEqual(n.headline, "導演分析課")
        XCTAssertTrue(n.pinned)
        XCTAssertEqual(n.blocks.count, 3, "只改標題時內容不動")
    }

    func testActionProjectMilestones() throws {
        let p = Project(name: "畢製")
        context.insert(p)
        try context.save()
        MuseApply.apply(try action(#"{"id":"a","kind":"action","action":"project_add_milestones","targetId":"\#(p.id.uuidString)","title":"","milestones":[{"title":"試映","date":"2027-02-20"}]}"#), in: context)
        try context.save()
        let m = try XCTUnwrap(p.sortedMilestones.first)
        XCTAssertEqual(m.title, "試映")
        MuseApply.apply(try action(#"{"id":"b","kind":"action","action":"milestone_done","targetId":"\#(m.id.uuidString)","title":"","done":true}"#), in: context)
        XCTAssertTrue(m.done)
        MuseApply.apply(try action(#"{"id":"c","kind":"action","action":"project_edit","targetId":"\#(p.id.uuidString)","title":"","finished":true}"#), in: context)
        XCTAssertTrue(p.finished)
    }

    func testNewKindsGearListDrawer() throws {
        MuseApply.apply(try item(#"{"id":"1","kind":"gear","title":"Rode 麥克風","group":"收音","ownership":"rent","rentPerDay":300}"#), in: context)
        MuseApply.apply(try item(#"{"id":"2","kind":"todolist","title":"期末","color":"red"}"#), in: context)
        MuseApply.apply(try item(#"{"id":"3","kind":"drawer","title":"旅行","keywords":["機票"]}"#), in: context)
        try context.save()
        let g = try XCTUnwrap(try context.fetch(FetchDescriptor<GearItem>()).first)
        XCTAssertEqual(g.group, "收音")
        XCTAssertEqual(g.rentPerDay, 300)
        XCTAssertFalse(g.owned)
        XCTAssertEqual(try context.fetch(FetchDescriptor<TodoList>()).first?.colorKey, "red")
        XCTAssertEqual(try context.fetch(FetchDescriptor<Drawer>()).first?.keywords, ["機票"])
    }

    // MARK: A 線：復原、專案範本與器材套組、快照

    func testUndoCreatedNoteRemovesNoteAndTodo() throws {
        let o = try XCTUnwrap(MuseApply.apply(try item(#"{"id":"1","kind":"note","title":"期中報告","due":"2026-12-24"}"#), in: context))
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TodoItem>()), 1)
        XCTAssertTrue(MuseActivity.perform(o.undo, targetID: o.targetID, in: context))
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TodoItem>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Note>()), 0)
    }

    func testUndoTodoEditRestoresOldValues() throws {
        let t = TodoItem(title: "原本", dueDate: Date())
        context.insert(t)
        try context.save()
        let o = try XCTUnwrap(MuseApply.apply(try item(#"{"id":"x","kind":"action","action":"todo_edit","targetId":"\#(t.id.uuidString)","title":"改過","due":""}"#), in: context))
        XCTAssertEqual(t.title, "改過")
        XCTAssertTrue(MuseActivity.perform(o.undo, targetID: o.targetID, in: context))
        XCTAssertEqual(t.title, "原本")
        XCTAssertNotNil(t.dueDate)
    }

    func testUndoNoteEditNeedsTarget() throws {
        let n = Note(text: "舊標題\n內容")
        context.insert(n)
        try context.save()
        let o = try XCTUnwrap(MuseApply.apply(try item(#"{"id":"x","kind":"action","action":"note_edit","targetId":"\#(n.id.uuidString)","title":"新標題"}"#), in: context))
        XCTAssertEqual(o.targetID, n.id)
        XCTAssertEqual(n.headline, "新標題")
        XCTAssertTrue(MuseActivity.perform(o.undo, targetID: o.targetID, in: context))
        XCTAssertEqual(n.headline, "舊標題")
    }

    func testRecordRoundTrip() throws {
        let o = try XCTUnwrap(MuseApply.apply(try item(#"{"id":"1","kind":"expense","title":"午餐","amount":120}"#), in: context))
        let r = MuseActivity.record(o)
        XCTAssertEqual(r.line, "花費：午餐")
        let data = try JSONEncoder().encode([r])
        let back = try JSONDecoder().decode([MuseRecord].self, from: data)
        XCTAssertTrue(back[0].undo.canUndo)
    }

    func testProjectWithTemplateAndGearKit() throws {
        let cam = GearItem(name: "A7IV")
        let mic = GearItem(name: "Rode")
        context.insert(cam); context.insert(mic)
        context.insert(GearKit(name: "訪談組", itemIDs: [cam.id, mic.id]))
        try context.save()
        let tplName = try XCTUnwrap(NoteTemplate.all.first).name
        MuseApply.apply(try item(#"{"id":"1","kind":"project","title":"訪談片","projectKind":"film","template":"\#(tplName)","gearKit":"訪談組","budget":20000}"#), in: context)
        try context.save()
        let p = try XCTUnwrap(try context.fetch(FetchDescriptor<Project>()).first)
        XCTAssertEqual(p.budget, 20000)
        let notes = try context.fetch(FetchDescriptor<Note>()).filter { $0.project?.id == p.id }
        XCTAssertEqual(notes.count, 2, "範本筆記＋器材單")
        let gearNote = try XCTUnwrap(notes.first { $0.headline.hasPrefix("器材單") })
        XCTAssertEqual(gearNote.blocks.filter { $0.type == .gear }.map(\.text), ["A7IV", "Rode"])
    }

    func testSnapshotUpcomingAndBudget() throws {
        let cal = Calendar.current
        let p = Project(name: "畢製")
        p.deadline = cal.date(byAdding: .day, value: 10, to: Date())
        context.insert(p)
        let m = Milestone(title: "開拍", date: cal.date(byAdding: .day, value: 3, to: Date())!)
        context.insert(m)
        m.project = p
        context.insert(TodoItem(title: "交報告", dueDate: cal.date(byAdding: .day, value: 2, to: Date())))
        context.insert(TodoItem(title: "很久以後", dueDate: cal.date(byAdding: .day, value: 90, to: Date())))
        let e = Expense(amount: 500, title: "租燈")
        e.projectID = p.id
        context.insert(e)
        try context.save()
        let s = MuseSnapshot.build(context)
        XCTAssertEqual(s.upcoming.map(\.type), ["todo", "milestone", "deadline"])
        XCTAssertFalse(s.upcoming.contains { $0.title == "很久以後" })
        XCTAssertEqual(s.projects.first?.spent, 500)
        XCTAssertFalse(s.today.isEmpty)
    }

    // MARK: 1.1.0 安全：待確認、衝突、筆記保護

    func testDecodeSafetyFields() throws {
        let i = try item(#"{"id":"a","kind":"action","action":"todo_edit","targetId":"x","title":"","confirm":"batch","expect":{"title":"交報告","due":""},"source":"claude"}"#)
        XCTAssertEqual(i.confirm, "batch")
        XCTAssertEqual(i.expect?["title"], "交報告")
        XCTAssertEqual(i.source, "claude")
    }

    func testDeletesAlwaysNeedConfirmEvenFromOldWorker() throws {
        let t = TodoItem(title: "交報告")
        context.insert(t)
        try context.save()
        let del = try item(#"{"id":"a","kind":"action","action":"todo_delete","targetId":"\#(t.id.uuidString)","title":""}"#)
        XCTAssertEqual(MuseConfirm.reason(for: del, in: context), "delete")
        let done = try item(#"{"id":"b","kind":"action","action":"todo_complete","targetId":"\#(t.id.uuidString)","title":""}"#)
        XCTAssertNil(MuseConfirm.reason(for: done, in: context))
        let batch = try item(#"{"id":"c","kind":"action","action":"todo_complete","targetId":"\#(t.id.uuidString)","title":"","confirm":"batch"}"#)
        XCTAssertEqual(MuseConfirm.reason(for: batch, in: context), "batch")
        XCTAssertNil(MuseConfirm.reason(for: try item(#"{"id":"d","kind":"todo","title":"新的"}"#), in: context))
    }

    func testConflictWhenChangedOnPhoneAfterSnapshot() throws {
        let t = TodoItem(title: "交報告")
        context.insert(t)
        try context.save()
        let edit = try item(#"{"id":"a","kind":"action","action":"todo_complete","targetId":"\#(t.id.uuidString)","title":"","expect":{"title":"交報告","due":""}}"#)
        XCTAssertNil(MuseConfirm.reason(for: edit, in: context))
        t.title = "交期末報告"   // 使用者在手機上改了
        XCTAssertEqual(MuseConfirm.reason(for: edit, in: context), "conflict")
        XCTAssertNil(MuseConfirm.reason(for: edit, in: context, touched: [t.id]), "同一批前面改過的不算衝突")
    }

    func testPendingQueueAddRemoveAndApprove() async throws {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: MuseConfirm.key)
        defer { defaults.removeObject(forKey: MuseConfirm.key) }
        let t = TodoItem(title: "買電池")
        context.insert(t)
        try context.save()
        let del = try item(#"{"id":"q1","kind":"action","action":"todo_delete","targetId":"\#(t.id.uuidString)","title":"","label":"刪除待辦","source":"claude"}"#)
        let p = MuseConfirm.pending(del, reason: "delete", in: context)
        XCTAssertEqual(p.name, "買電池")
        XCTAssertEqual(p.sourceName, "Claude")
        MuseConfirm.add([p, p])
        XCTAssertEqual(MuseConfirm.load().count, 1)
        XCTAssertFalse(t.isDone)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TodoItem>()), 1, "還沒按之前不會刪")
        let ok = await MuseConfirm.approve(p, in: context)
        XCTAssertTrue(ok)
        XCTAssertTrue(MuseConfirm.load().isEmpty)
        MuseConfirm.add([p])
        MuseConfirm.reject(p)
        XCTAssertTrue(MuseConfirm.load().isEmpty)
    }

    func testNoteEditDoesNotReplaceLongOrRichBody() throws {
        let long = Note(text: "長筆記\n" + String(repeating: "字", count: MuseSnapshot.excerptLength + 50))
        context.insert(long)
        var img = Block(.image)
        img.photo = "a.jpg"
        let rich = Note(text: "")
        rich.blocks = [Block(.text, text: "有圖"), img]
        rich.text = "有圖筆記\n有圖"
        context.insert(rich)
        let short = Note(text: "短筆記\n一行")
        context.insert(short)
        try context.save()
        XCTAssertTrue(long.museTruncated)
        XCTAssertTrue(rich.museRich)
        XCTAssertFalse(short.museRich || short.museTruncated)

        for n in [long, rich] {
            let before = n.blocksOrLegacy.count
            MuseApply.apply(try item(#"{"id":"e","kind":"action","action":"note_edit","targetId":"\#(n.id.uuidString)","title":"","body":"全部換掉"}"#), in: context)
            XCTAssertEqual(n.blocksOrLegacy.count, before, "內容沒被換掉")
            XCTAssertFalse(n.bodyText.contains("全部換掉"))
        }
        MuseApply.apply(try item(#"{"id":"f","kind":"action","action":"note_edit","targetId":"\#(short.id.uuidString)","title":"","body":"新內容"}"#), in: context)
        XCTAssertEqual(short.blocks.map(\.text), ["新內容"])

        let snap = MuseSnapshot.build(context)
        XCTAssertEqual(snap.notes.first { $0.id == long.id.uuidString }?.truncated, true)
        XCTAssertEqual(snap.notes.first { $0.id == rich.id.uuidString }?.rich, true)
    }

    // MARK: 1.1：名稱比對嚴格化、回報結果、makeTodo、花費／器材／課程修改

    private struct Named { var name: String }

    func testMatchPrefersExactAndRefusesAmbiguous() {
        let all = [Named(name: "畢製"), Named(name: "畢製前導片"), Named(name: "畢製正片"), Named(name: "Vlog")]
        XCTAssertEqual(MuseApply.match("畢製", in: all, name: { $0.name })?.name, "畢製", "完全相同優先")
        XCTAssertEqual(MuseApply.match("vlog", in: all, name: { $0.name })?.name, "Vlog", "不分大小寫")
        XCTAssertEqual(MuseApply.match("前導", in: all, name: { $0.name })?.name, "畢製前導片", "只有一個包含的候選")
        XCTAssertNil(MuseApply.match("製", in: all.filter { $0.name != "畢製" }, name: { $0.name }), "好幾個相近的就不猜")
        XCTAssertNil(MuseApply.match("期末", in: all, name: { $0.name }))
    }

    func testAmbiguousProjectIsNotAttachedAndReported() throws {
        context.insert(Project(name: "畢製前導片"))
        context.insert(Project(name: "畢製正片"))
        try context.save()
        let (o, r) = MuseApply.applyReporting(try item(#"{"id":"1","kind":"todo","title":"寫分鏡","project":"畢製"}"#), in: context)
        XCTAssertNotNil(o)
        XCTAssertEqual(r.status, "ok")
        XCTAssertTrue(r.detail?.contains("找不到專案「畢製」") ?? false, r.detail ?? "")
        let t = try XCTUnwrap(try context.fetch(FetchDescriptor<TodoItem>()).first)
        XCTAssertNil(t.projectID)
    }

    func testReportSaysWhereItWent() throws {
        context.insert(Drawer(name: "拍片"))
        context.insert(Project(name: "畢製"))
        try context.save()
        let (_, r) = MuseApply.applyReporting(try item(#"{"id":"1","kind":"note","title":"分鏡想法","drawer":"拍片","project":"畢製","due":"2026-12-24"}"#), in: context)
        XCTAssertEqual(r.status, "ok")
        XCTAssertEqual(r.detail, "放在抽屜「拍片」、專案《畢製》、另外建了待辦")
    }

    func testReportStatusesForFailures() throws {
        let missing = UUID().uuidString
        XCTAssertEqual(MuseApply.applyReporting(try item(#"{"id":"1","kind":"action","action":"todo_complete","targetId":"\#(missing)","title":""}"#), in: context).1.status, "notFound")
        XCTAssertEqual(MuseApply.applyReporting(try item(#"{"id":"2","kind":"action","action":"rocket_launch","targetId":"\#(missing)","title":""}"#), in: context).1.status, "unsupported")
        XCTAssertEqual(MuseApply.applyReporting(try item(#"{"id":"3","kind":"whiteboard","title":"x"}"#), in: context).1.status, "unsupported")
        XCTAssertEqual(MuseApply.applyReporting(try item(#"{"id":"4","kind":"expense","title":"沒金額"}"#), in: context).1.status, "invalid")
        MuseApply.apply(try item(#"{"id":"5","kind":"drawer","title":"旅行"}"#), in: context)
        XCTAssertEqual(MuseApply.applyReporting(try item(#"{"id":"6","kind":"drawer","title":"旅行"}"#), in: context).1.status, "duplicate")
    }

    func testNoteWithDueCanSkipTodo() throws {
        MuseApply.apply(try item(#"{"id":"1","kind":"note","title":"期中報告","due":"2026-12-24","makeTodo":false}"#), in: context)
        try context.save()
        XCTAssertNotNil(try context.fetch(FetchDescriptor<Note>()).first?.dueDate)
        XCTAssertEqual(try context.fetch(FetchDescriptor<TodoItem>()).count, 0)
        MuseApply.apply(try item(#"{"id":"2","kind":"note","title":"期末報告","due":"2026-12-31"}"#), in: context)
        try context.save()
        XCTAssertEqual(try context.fetch(FetchDescriptor<TodoItem>()).count, 1, "預設照舊多建一件待辦")
    }

    func testExpenseEditDeleteAndUndo() throws {
        let e = Expense(amount: 120, title: "午餐", categoryKey: "food")
        context.insert(e)
        try context.save()
        let eid = e.id
        let id = eid.uuidString
        let edit = try XCTUnwrap(MuseApply.apply(try item(#"{"id":"a","kind":"action","action":"expense_edit","targetId":"\#(id)","title":"晚餐","amount":180}"#), in: context))
        XCTAssertEqual(e.amount, 180)
        XCTAssertEqual(e.title, "晚餐")
        XCTAssertTrue(MuseActivity.perform(edit.undo, targetID: edit.targetID, in: context))
        XCTAssertEqual(e.amount, 120)
        XCTAssertEqual(e.title, "午餐")

        let del = try XCTUnwrap(MuseApply.apply(try item(#"{"id":"b","kind":"action","action":"expense_delete","targetId":"\#(id)","title":""}"#), in: context))
        try context.save()
        XCTAssertEqual(try context.fetch(FetchDescriptor<Expense>()).count, 0)
        XCTAssertTrue(MuseActivity.perform(del.undo, targetID: del.targetID, in: context))
        try context.save()
        let back = try XCTUnwrap(try context.fetch(FetchDescriptor<Expense>()).first)
        XCTAssertEqual(back.id, eid)
        XCTAssertEqual(back.amount, 120)
    }

    func testGearEditAndUndo() throws {
        let g = GearItem(name: "A7IV")
        context.insert(g)
        try context.save()
        let o = try XCTUnwrap(MuseApply.apply(try item(#"{"id":"a","kind":"action","action":"gear_edit","targetId":"\#(g.id.uuidString)","title":"","ownership":"rent","rentPerDay":800}"#), in: context))
        XCTAssertEqual(g.defaultOwnership, "rent")
        XCTAssertFalse(g.owned)
        XCTAssertEqual(g.rentPerDay, 800)
        XCTAssertTrue(MuseActivity.perform(o.undo, targetID: o.targetID, in: context))
        XCTAssertEqual(g.defaultOwnership, "own")
        XCTAssertEqual(g.rentPerDay, 0)
    }

    func testProjectEditCourseSettings() throws {
        let p = Project(name: "導演分析課", kind: ProjectKind.course.rawValue)
        context.insert(p)
        try context.save()
        let o = try XCTUnwrap(MuseApply.apply(try item(#"{"id":"a","kind":"action","action":"project_edit","targetId":"\#(p.id.uuidString)","title":"","classSlots":"1 09:10-12:00;3 13:10-15:00","geminiURL":"https://gemini.google.com/notebook/x","termStart":"2027-02-17"}"#), in: context))
        XCTAssertEqual(p.classSlots, "1 09:10-12:00;3 13:10-15:00")
        XCTAssertEqual(p.geminiURL, "https://gemini.google.com/notebook/x")
        XCTAssertNotNil(p.termStart)
        let s = MuseSnapshot.build(context)
        let row = try XCTUnwrap(s.projects.first { $0.id == p.id.uuidString })
        XCTAssertEqual(row.classSlots, "1 09:10-12:00;3 13:10-15:00")
        XCTAssertEqual(row.termStart, "2027-02-17")
        XCTAssertTrue(MuseActivity.perform(o.undo, targetID: o.targetID, in: context))
        XCTAssertEqual(p.classSlots, "")
        XCTAssertNil(p.geminiURL)
    }

    func testSnapshotHasArchivedNotesAndIds() throws {
        let n = Note(text: "舊靈感")
        n.archived = true
        context.insert(n)
        let e = Expense(amount: 90, title: "咖啡")
        context.insert(e)
        let g = GearItem(name: "Rode")
        context.insert(g)
        try context.save()
        let s = MuseSnapshot.build(context)
        XCTAssertEqual(s.archivedNotes.map(\.id), [n.id.uuidString])
        XCTAssertFalse(s.notes.contains { $0.id == n.id.uuidString })
        XCTAssertEqual(s.expenses.first?.id, e.id.uuidString)
        XCTAssertEqual(s.gear.first?.id, g.id.uuidString)
    }
}
