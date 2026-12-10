import Foundation
import SwiftData

/// 課堂整理貼回（L4）：抓「## 作業與考試」每一行「- 項目｜M/D｜補充」→ 待辦；考試另外加複習待辦、課程日期表。
struct ClassDue: Equatable, Identifiable {
    var id: String { title + "|" + String(date.timeIntervalSince1970) }
    var title: String
    var date: Date
    var hasTime: Bool
    var note: String
    var isExam: Bool
}

enum ClassReply {
    static let examWords = ["考", "測驗", "小考", "quiz", "Quiz", "exam", "Exam"]

    /// 看起來像課堂整理嗎：有「作業與考試」那段，或有兩個以上的 [mm:ss]。
    static func looksLikeClassNotes(_ text: String) -> Bool {
        if text.range(of: #"(?m)^#{1,6}\s*作業"#, options: .regularExpression) != nil { return true }
        return TimeTag.all(in: text).count >= 2
    }

    static func dues(_ text: String, now: Date = Date()) -> [ClassDue] {
        var out: [ClassDue] = []
        var inSection = false
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                let h = line.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                inSection = h.hasPrefix("作業") || h.hasPrefix("考試") || h.contains("作業與考試") || h.contains("作業／考試")
                continue
            }
            guard inSection, !line.isEmpty else { continue }
            // 表格的分隔線、表頭
            if line.range(of: #"^\|?\s*:?-{2,}"#, options: .regularExpression) != nil { continue }
            var body = line
            if let r = body.range(of: #"^([-*+•・]|\d{1,2}[.)、])\s*(\[[ xX]\]\s*)?"#, options: .regularExpression) {
                body = String(body[r.upperBound...])
            }
            body = body.trimmingCharacters(in: CharacterSet(charactersIn: "| ").union(.whitespaces))
            let cells = body.components(separatedBy: CharacterSet(charactersIn: "｜|"))
                .map { MarkdownImporter.clean($0.trimmingCharacters(in: .whitespaces)) }
                .filter { !$0.isEmpty }
            guard let title = cells.first, title != "無", !["項目", "名稱"].contains(title) else { continue }
            let datePart = cells.count > 1 ? cells[1] : ""
            guard let parsed = DateParser.parse(datePart, now: now, requireDay: true)
                    ?? DateParser.parse(body, now: now, requireDay: true) else { continue }
            let rest = cells.count > 2 ? cells[2...].joined(separator: " ") : ""
            let name = cells.count > 1 ? title : stripDate(title)
            out.append(ClassDue(title: name.isEmpty ? title : name, date: parsed.date, hasTime: parsed.hasTime,
                                note: rest, isExam: examWords.contains { title.contains($0) }))
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }
    }

    /// 「期中報告 11/20 交」→「期中報告 交」
    private static func stripDate(_ s: String) -> String {
        s.replacingOccurrences(of: #"(?<![\d/])\d{1,2}/\d{1,2}(?![\d/])|\d{1,2}月\d{1,2}[日號]?"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// 存起來：待辦（清單「學校」）、考試再加「考前 3 天複習」＋課程日期表（里程碑）。回傳加了幾件。
    @MainActor
    @discardableResult
    static func save(_ dues: [ClassDue], courseID: UUID?, noteID: UUID?, examExtras: Bool, in ctx: ModelContext) -> Int {
        guard !dues.isEmpty else { return 0 }
        let school = schoolList(ctx)
        var course: Project?
        if let cid = courseID {
            course = (try? ctx.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == cid })))?.first
        }
        let existing = (try? ctx.fetch(FetchDescriptor<TodoItem>())) ?? []
        let cal = Calendar.current
        func exists(_ title: String, _ d: Date) -> Bool {
            existing.contains { $0.title == title && $0.dueDate.map { cal.isDate($0, inSameDayAs: d) } == true }
        }
        var made = 0
        for d in dues {
            let title = String(d.title.prefix(80))
            if !exists(title, d.date) {
                let t = TodoItem(title: title, dueDate: d.date, hasTime: d.hasTime)
                t.notes = d.note
                t.sourceNoteID = noteID
                t.list = school
                t.projectID = course?.id
                if d.isExam && examExtras { t.remindOffsets = [-7 * 1440, -1440, 0] }
                ctx.insert(t)
                made += 1
            }
            guard d.isExam && examExtras else { continue }
            if let review = cal.date(byAdding: .day, value: -3, to: cal.startOfDay(for: d.date)), review >= cal.startOfDay(for: Date()) {
                let rt = "複習：" + d.title
                if !exists(rt, review) {
                    let t = TodoItem(title: rt, dueDate: review)
                    t.sourceNoteID = noteID
                    t.list = school
                    t.projectID = course?.id
                    ctx.insert(t)
                    made += 1
                }
            }
            if let c = course, !c.liveMilestones.contains(where: { $0.title == d.title && cal.isDate($0.date, inSameDayAs: d.date) }) {
                let m = Milestone(title: d.title, date: d.date)
                m.hasTime = d.hasTime
                m.icon = "emoji:pencil"
                m.project = c
                ctx.insert(m)
            }
        }
        try? ctx.save()
        return made
    }

    /// 待辦清單「學校」（沒有就建一個）。
    @MainActor
    static func schoolList(_ ctx: ModelContext) -> TodoList? {
        let lists = (try? ctx.fetch(FetchDescriptor<TodoList>())) ?? []
        if let l = lists.first(where: { $0.name == "學校" }) { return l }
        let l = TodoList(name: "學校", colorKey: "blue", icon: "emoji:books", sortIndex: (lists.map(\.sortIndex).max() ?? 0) + 1)
        ctx.insert(l)
        return l
    }
}
