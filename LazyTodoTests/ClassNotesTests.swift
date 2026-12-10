import XCTest
@testable import LazyTodo

/// 課堂筆記：時間標籤、上課時段、檔名、下課建的區塊、貼回抓作業與考試。
final class ClassNotesTests: XCTestCase {
    private let cal = Calendar.current
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    // MARK: - 時間標籤

    func testTimeTagParsing() {
        XCTAssertEqual(TimeTag.all(in: "鏡頭語言 [12:34] 和 [1:02:03]"), [754, 3723])
        XCTAssertEqual(TimeTag.first(in: "[0:05] 開場"), 5)
        XCTAssertNil(TimeTag.first(in: "沒有標籤 12:34"))
        XCTAssertNil(TimeTag.first(in: "[12:75] 不是時間"))
    }

    func testTimeTagFormat() {
        XCTAssertEqual(TimeTag.format(5), "0:05")
        XCTAssertEqual(TimeTag.format(754.9), "12:34")
        XCTAssertEqual(TimeTag.format(3723), "1:02:03")
        XCTAssertEqual(TimeTag.tag(65), "[1:05]")
    }

    // MARK: - 上課時段

    func testSlotsRoundTrip() {
        let slots = [ClassSlot(weekday: 1, start: 9 * 60 + 10, end: 12 * 60), ClassSlot(weekday: 3, start: 13 * 60 + 10, end: 15 * 60)]
        let s = ClassSchedule.encode(slots)
        XCTAssertEqual(s, "1 09:10-12:00;3 13:10-15:00")
        XCTAssertEqual(ClassSchedule.decode(s), slots)
        XCTAssertTrue(ClassSchedule.decode("亂打的").isEmpty)
    }

    func testPicksCourseByTime() {
        // 2026-12-09 是週三
        let wed = date(2026, 12, 9, 13, 30)
        XCTAssertEqual(ClassSchedule.weekday(wed), 3)
        let a = UUID(), b = UUID()
        let courses = [(id: a, slots: ClassSchedule.decode("1 09:10-12:00")), (id: b, slots: ClassSchedule.decode("3 13:10-15:00"))]
        XCTAssertEqual(ClassSchedule.pick(courses, now: wed), b)
        XCTAssertEqual(ClassSchedule.pick(courses, now: date(2026, 12, 9, 12, 55)), b)   // 提早 20 分鐘也算
        XCTAssertNil(ClassSchedule.pick(courses, now: date(2026, 12, 9, 18, 0)))
    }

    func testWeekNumberAndNames() {
        let start = date(2026, 9, 7)
        let w = ClassSchedule.week(termStart: start, now: date(2026, 12, 9))
        XCTAssertEqual(w, 14)
        XCTAssertNil(ClassSchedule.week(termStart: nil, now: date(2026, 12, 9)))
        XCTAssertEqual(ClassSchedule.noteTitle(course: "導演分析課", date: date(2026, 12, 9), week: 13, lesson: 2), "導演分析課 12/9 第 13 週")
        XCTAssertEqual(ClassSchedule.noteTitle(course: "導演分析課", date: date(2026, 12, 9), week: nil, lesson: 2), "導演分析課 12/9 第 2 堂")
        XCTAssertEqual(ClassSchedule.fileBase(course: "導演分析課", week: 13, date: date(2026, 12, 9)), "導演分析課 W13 12-09")
        XCTAssertEqual(ClassSchedule.fileBase(course: "影像/美學", week: nil, date: date(2026, 3, 2)), "影像 美學 03-02")
    }

    // MARK: - 下課建的區塊

    func testNoteBlocksFromMarks() {
        let marks = [
            ClassMark(kind: "star", t: 600),
            ClassMark(kind: "photo", t: 120, text: "鏡頭語言", photo: "a.jpg"),
            ClassMark(kind: "text", t: 900, text: "期中考考到第五章"),
        ]
        let bs = ClassNoteBuilder.blocks(files: ["x.m4a"], duration: 3600, marks: marks, week: 13)
        XCTAssertEqual(bs.first?.type, .audio)
        XCTAssertEqual(bs.first?.url, "x.m4a")
        XCTAssertEqual(bs.first?.duration, 3600)
        XCTAssertEqual(bs.first?.week, 13)
        XCTAssertEqual(bs.first?.audioMarks?.map(\.t), [120, 600, 900])   // 依時間排好
        XCTAssertEqual(bs[1].text, "時間軸")
        XCTAssertEqual(bs[2].text, "[2:00] 簡報 1")
        XCTAssertEqual(bs[3].type, .image)
        XCTAssertEqual(bs[3].body, "鏡頭語言")
        XCTAssertEqual(bs[4].text, "[10:00] ★ 重點")
        XCTAssertEqual(bs[5].text, "[15:00] 期中考考到第五章")
        // 簡報文字辨識可以搜尋
        XCTAssertTrue(bs.plainText.contains("鏡頭語言"))
    }

    func testNoteBlocksWhenMergeFailed() {
        let bs = ClassNoteBuilder.blocks(files: ["id/seg-000.m4a", "id/seg-001.m4a"], duration: 600, marks: [], week: nil)
        XCTAssertEqual(bs.map(\.type), [.audio, .audio])
        XCTAssertEqual(bs.map(\.text), ["課堂錄音 第 1 段", "課堂錄音 第 2 段"])
    }

    func testAudioBlockCountsAsContent() {
        let n = Note(text: "導演分析課")
        n.blocks = [Block(.audio)]
        XCTAssertFalse(n.isEmptyPlaceholder)
    }

    // MARK: - 貼回

    private let reply = """
    # 鏡頭語言與場面調度
    ## 重點
    - 長鏡頭的節奏 [12:34]
    - 老師強調：軸線不能跳 [45:10]

    ## 作業與考試
    - 分鏡作業｜12/16｜交紙本
    - 期末考｜1/13｜第 1–8 章
    - 讀第 6 章
    """

    func testDetectsClassReply() {
        XCTAssertTrue(ClassReply.looksLikeClassNotes(reply))
        XCTAssertTrue(ClassReply.looksLikeClassNotes("- a [1:00]\n- b [2:00]"))
        XCTAssertFalse(ClassReply.looksLikeClassNotes("# 一般回覆\n- 沒有時間"))
    }

    func testDuesFromReply() {
        let dues = ClassReply.dues(reply, now: date(2026, 12, 9))
        XCTAssertEqual(dues.map(\.title), ["分鏡作業", "期末考"])
        XCTAssertEqual(dues.map(\.isExam), [false, true])
        XCTAssertEqual(dues.first?.note, "交紙本")
        XCTAssertTrue(cal.isDate(dues[0].date, inSameDayAs: date(2026, 12, 16)))
        XCTAssertTrue(cal.isDate(dues[1].date, inSameDayAs: date(2027, 1, 13)))
    }

    func testDuesNone() {
        XCTAssertTrue(ClassReply.dues("## 作業與考試\n- 無", now: date(2026, 12, 9)).isEmpty)
        XCTAssertTrue(ClassReply.dues("## 重點\n- 12/20 不在作業那段", now: date(2026, 12, 9)).isEmpty)
    }

    func testDuesFromTable() {
        let t = """
        ## 作業與考試
        | 項目 | 日期 | 補充 |
        |---|---|---|
        | 期中報告 | 11/20 | 3000 字 |
        """
        let dues = ClassReply.dues(t, now: date(2026, 11, 1))
        XCTAssertEqual(dues.map(\.title), ["期中報告"])
        XCTAssertEqual(dues.first?.note, "3000 字")
    }

    func testTimeTagsSurviveMarkdownImport() {
        let bs = MarkdownImporter.parse(reply)
        XCTAssertTrue(bs.contains { TimeTag.first(in: $0.text) == 754 })
    }

    func testInsertAtTopGoesUnderAudio() {
        var audio = Block(.audio); audio.url = "x.m4a"
        let old = [audio, Block(.h2, text: "時間軸")]
        let out = PasteBackTarget.insertAtTop([Block(.h2, text: "AI 整理")], into: old)
        XCTAssertEqual(out.map(\.text), ["", "AI 整理", "時間軸"])
        let plain = PasteBackTarget.insertAtTop([Block(.text, text: "a")], into: [Block(.text, text: "b")])
        XCTAssertEqual(plain.map(\.text), ["a", "b"])
    }

    func testClassPromptHasTimeTagsAndDueFormat() {
        let p = PromptDefaults.specs.first { $0.key == "class" }
        XCTAssertNotNil(p)
        XCTAssertTrue(p?.body.contains("[分:秒]") ?? false)
        XCTAssertTrue(p?.body.contains("## 作業與考試") ?? false)
        XCTAssertTrue(p?.body.contains("{內容}") ?? false)
    }
}
