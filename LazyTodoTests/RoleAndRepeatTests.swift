import XCTest
import SwiftData
@testable import LazyTodo

/// 抽屜用途（改名後提醒、自動歸類照樣有效）＋重複待辦誤勾取消時收回下一次。
@MainActor
final class RoleAndRepeatTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        let config = ModelConfiguration(schema: Persistence.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        container = try ModelContainer(for: Persistence.schema, configurations: [config])
    }

    private func drawers() -> [Drawer] {
        (try? context.fetch(FetchDescriptor<Drawer>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
    }

    // MARK: 抽屜用途

    func testSeedGivesRoles() {
        DrawerDefaults.seedIfNeeded(context)
        XCTAssertEqual(drawers().with(.film)?.name, "拍片")
        XCTAssertEqual(drawers().with(.draft)?.name, "草稿")
        XCTAssertEqual(drawers().with(.shopping)?.name, "要買")
    }

    func testRenamedFilmDrawerStillFound() {
        DrawerDefaults.seedIfNeeded(context)
        let film = try! XCTUnwrap(drawers().first { $0.name == "拍片" })
        film.name = "影像創作"
        try? context.save()
        XCTAssertEqual(drawers().with(.film)?.id, film.id)
        XCTAssertTrue(film.hasRole(.film))

        // 拍片專案的筆記放進改名後的拍片抽屜
        let p = Project(name: "畢製", kind: ProjectKind.film.rawValue)
        context.insert(p)
        let tpl = try! XCTUnwrap(NoteTemplate.all.first)
        let n = ProjectOps.createNote(template: tpl, title: "分鏡", project: p, context: context, drawers: drawers())
        XCTAssertEqual(n.drawer?.id, film.id)
    }

    func testRenamedDraftCountsInWeeklyStale() {
        DrawerDefaults.seedIfNeeded(context)
        let draft = try! XCTUnwrap(drawers().first { $0.name == "草稿" })
        draft.name = "提示詞暫存"
        XCTAssertTrue(draft.hasRole(.draft))
        XCTAssertFalse(drawers().first { $0.name == "技巧" }!.hasRole(.draft))
    }

    func testOldDataMigratesRolesByName() {
        // 舊版建的抽屜沒有用途
        context.insert(Drawer(name: "拍片", sortIndex: 0))
        context.insert(Drawer(name: "草稿", sortIndex: 1))
        try? context.save()
        DrawerDefaults.seedIfNeeded(context)   // 已經有抽屜 → 只做遷移
        let ds = drawers()
        XCTAssertEqual(ds.first { $0.name == "拍片" }?.role, "film")
        XCTAssertEqual(ds.first { $0.name == "草稿" }?.role, "draft")
        // 遷移後再改名也認得
        ds.first { $0.name == "拍片" }!.name = "拍攝"
        XCTAssertEqual(drawers().with(.film)?.name, "拍攝")
    }

    func testNewDrawerNamedLikeOldOneDoesNotStealRole() {
        DrawerDefaults.seedIfNeeded(context)
        let film = try! XCTUnwrap(drawers().first { $0.name == "拍片" })
        film.name = "影像"
        context.insert(Drawer(name: "拍片", sortIndex: 99))   // 之後又建一個叫「拍片」的
        try? context.save()
        XCTAssertEqual(drawers().with(.film)?.id, film.id, "有標用途的優先")
    }

    func testShoppingFollowsRenamedDrawer() {
        DrawerDefaults.seedIfNeeded(context)
        let buy = try! XCTUnwrap(drawers().first { $0.name == "要買" })
        buy.name = "購物"
        let note = GearOps.addToShopping("電池", in: context)
        XCTAssertEqual(note.drawer?.id, buy.id)
    }

    // MARK: 重複待辦

    private func repeating(_ title: String) -> TodoItem {
        let t = TodoItem(title: title, dueDate: Calendar.current.startOfDay(for: Date()))
        t.rule = RepeatRule(raw: "daily")
        context.insert(t)
        try? context.save()
        return t
    }

    private func allTodos() -> [TodoItem] { (try? context.fetch(FetchDescriptor<TodoItem>())) ?? [] }

    func testUncheckReclaimsUntouchedNext() {
        let t = repeating("吃藥")
        TodoOps.setDone(t, true, in: context)
        XCTAssertEqual(allTodos().count, 2, "勾完產生下一次")
        TodoOps.setDone(t, false, in: context)
        XCTAssertEqual(allTodos().count, 1, "誤勾取消：下一次收回")
        XCTAssertFalse(t.repeatSpawned)
        TodoOps.setDone(t, true, in: context)
        XCTAssertEqual(allTodos().count, 2, "再勾一次會重新產生，不會變三件")
    }

    func testUncheckKeepsEditedNext() {
        let t = repeating("健身")
        TodoOps.setDone(t, true, in: context)
        let next = try! XCTUnwrap(allTodos().first { $0.id != t.id })
        next.notes = "改成游泳"
        TodoOps.setDone(t, false, in: context)
        XCTAssertEqual(allTodos().count, 2, "下一次已經被改過就留著")
        TodoOps.setDone(t, true, in: context)
        XCTAssertEqual(allTodos().count, 2, "已經產生過就不再產生")
    }

    func testUncheckAfterNextDeleted() {
        let t = repeating("倒垃圾")
        TodoOps.setDone(t, true, in: context)
        let next = try! XCTUnwrap(allTodos().first { $0.id != t.id })
        context.delete(next)
        try? context.save()
        TodoOps.setDone(t, false, in: context)
        TodoOps.setDone(t, true, in: context)
        XCTAssertEqual(allTodos().count, 2, "下一次被刪掉後重勾，會再產生一次")
    }
}
