import XCTest
import SwiftData
@testable import LazyTodo

/// 小工具「本週＋本月」的日期計算（週一開頭）。
final class AgendaTests: XCTestCase {
    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d))!
    }

    func testWeekStartsMonday() {
        let w = DayAgenda.week(containing: day(2026, 12, 11))   // 週五
        XCTAssertEqual(w.count, 7)
        XCTAssertEqual(w.first, day(2026, 12, 7))
        XCTAssertEqual(w.last, day(2026, 12, 13))
        // 週日屬於前面那週
        XCTAssertEqual(DayAgenda.week(containing: day(2026, 12, 13)).first, day(2026, 12, 7))
    }

    func testMonthGrid() {
        let g = DayAgenda.monthGrid(containing: day(2026, 12, 11))
        XCTAssertEqual(g.count, 35)                       // 11/30（週一）到 1/3（週日）
        XCTAssertEqual(g.first, day(2026, 11, 30))
        XCTAssertEqual(g.last, day(2027, 1, 3))
        let six = DayAgenda.monthGrid(containing: day(2026, 3, 1))   // 3/1 是週日 → 6 排
        XCTAssertEqual(six.count, 42)
    }

    func testParseDayLink() {
        XCTAssertEqual(AppRouter.parseDay("2026-12-15"), day(2026, 12, 15))
        XCTAssertNil(AppRouter.parseDay("abc"))
    }

    // MARK: 時間／截止標示、別忘了

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func item(_ kind: DayAgenda.Kind, _ date: Date, time: Bool = false, title: String = "事") -> DayAgenda.Item {
        DayAgenda.Item(id: UUID(), kind: kind, title: title, colorKey: nil, done: false, date: date, hasTime: time)
    }

    func testDueLabelTodayList() {
        let now = at(2026, 12, 11, 10, 0)
        // 有時間：寫時間；過了時間標紅
        XCTAssertEqual(DayAgenda.dueLabel(item(.todo, at(2026, 12, 11, 14, 30), time: true), now: now),
                       DayAgenda.DueLabel(text: "14:30", urgent: false))
        XCTAssertEqual(DayAgenda.dueLabel(item(.todo, at(2026, 12, 11, 9, 5), time: true), now: now),
                       DayAgenda.DueLabel(text: "09:05", urgent: true))
        // 沒時間的待辦、專案期限：今天截止（紅）
        XCTAssertEqual(DayAgenda.dueLabel(item(.todo, day(2026, 12, 11)), now: now),
                       DayAgenda.DueLabel(text: "今天截止", urgent: true))
        XCTAssertEqual(DayAgenda.dueLabel(item(.deadline, day(2026, 12, 11)), now: now).text, "今天截止")
        XCTAssertEqual(DayAgenda.dueLabel(item(.milestone, day(2026, 12, 11)), now: now),
                       DayAgenda.DueLabel(text: "里程碑", urgent: false))
    }

    func testTodayTag() {
        XCTAssertEqual(DayAgenda.todayTag(item(.todo, at(2026, 12, 11, 14, 0), time: true)), "14:00")
        XCTAssertEqual(DayAgenda.todayTag(item(.todo, day(2026, 12, 11))), "今天截止")
        XCTAssertEqual(DayAgenda.todayTag(item(.milestone, day(2026, 12, 11))), "今天截止")
        XCTAssertEqual(DayAgenda.todayTag(item(.deadline, day(2026, 12, 11))), "今天截止")
    }

    func testDueLabelWithDay() {
        let now = at(2026, 12, 11, 10, 0)
        XCTAssertEqual(DayAgenda.dueLabel(item(.todo, day(2026, 12, 12)), now: now, withDay: true).text, "明天截止")
        XCTAssertEqual(DayAgenda.dueLabel(item(.todo, at(2026, 12, 12, 8, 0), time: true), now: now, withDay: true).text, "明天 08:00")
        XCTAssertEqual(DayAgenda.dueLabel(item(.deadline, day(2026, 12, 18)), now: now, withDay: true),
                       DayAgenda.DueLabel(text: "12/18 截止 · 7 天後", urgent: false))
        XCTAssertEqual(DayAgenda.dueLabel(item(.milestone, day(2026, 12, 12)), now: now, withDay: true).text, "明天 · 里程碑")
    }

    func testRemindersLimitKeepsGear() {
        let now = at(2026, 12, 11, 10, 0)
        let tmr = (0..<4).map { item(.todo, day(2026, 12, 12), title: "事\($0)") }
        let gear = DayAgenda.GearReminder(id: UUID(), title: "短片", names: ["攝影機", "腳架", "麥克風", "燈"],
                                          date: day(2026, 12, 12), isChecklist: false)
        // 4 件明天的事＋1 筆器材：最多 3 行，器材一定留一行
        let r = DayAgenda.reminders(tomorrow: tmr, gear: [gear], now: now)
        XCTAssertEqual(r.shown.count, 3)
        XCTAssertEqual(r.shown.filter { $0.kind == .gear }.count, 1)
        XCTAssertEqual(r.hidden, 2)
        let g = try! XCTUnwrap(r.shown.first { $0.kind == .gear })
        XCTAssertEqual(g.text, "器材：攝影機、腳架、麥克風 等 4 件")
        XCTAssertEqual(g.tag, "明天拍")
        XCTAssertEqual(g.line, "明天拍片 · 帶 攝影機、腳架、麥克風 等 4 件")
        XCTAssertEqual(r.shown.first?.line, "明天：事0")
        // 只有器材
        XCTAssertEqual(DayAgenda.reminders(tomorrow: [], gear: [gear], now: now).shown.count, 1)
        // 都沒有
        XCTAssertTrue(DayAgenda.reminders(tomorrow: [], gear: [], now: now).shown.isEmpty)
    }

    @MainActor
    func testGearRemindersFromFilmNote() throws {
        let config = ModelConfiguration(schema: Persistence.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: Persistence.schema, configurations: [config])
        let ctx = container.mainContext
        DrawerDefaults.seedIfNeeded(ctx)
        let film = try XCTUnwrap(try ctx.fetch(FetchDescriptor<Drawer>()).first { $0.hasRole(.film) })

        let now = at(2026, 12, 11, 10, 0)
        let n = Note(text: "短片拍攝")
        n.drawer = film
        n.dueDate = day(2026, 12, 12)
        var packed = Block.gearLine("三腳架"); packed.gear?.status = "packed"
        n.blocks = [Block.gearLine("攝影機"), packed, Block.gearLine("麥克風")]
        ctx.insert(n)

        // 不是拍片抽屜、或日期太遠的不算
        let other = Note(text: "別的")
        other.dueDate = day(2026, 12, 12)
        other.blocks = [Block.gearLine("不該出現")]
        ctx.insert(other)
        let far = Note(text: "下週")
        far.drawer = film
        far.dueDate = day(2026, 12, 20)
        far.blocks = [Block.gearLine("太遠")]
        ctx.insert(far)
        try ctx.save()

        let list = DayAgenda.gearReminders(now: now, in: ctx)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.names, ["攝影機", "麥克風"])    // 已裝箱的不算
        XCTAssertFalse(list.first?.isChecklist ?? true)
    }
}
