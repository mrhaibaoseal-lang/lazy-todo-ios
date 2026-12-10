import Foundation
import SwiftData

/// 下課 → 自動建一則課堂筆記：標題「<課名> 12/9 第 N 週」、音訊區塊（上面標簡報／重點）、時間軸。
enum ClassNoteBuilder {
    /// 只組區塊（單元測試用）。
    static func blocks(files: [String], duration: Double, marks: [ClassMark], week: Int?) -> [Block] {
        var out: [Block] = []
        let sorted = marks.sorted { $0.t < $1.t }
        for (i, f) in files.enumerated() {
            var a = Block(.audio, text: files.count > 1 ? "課堂錄音 第 \(i + 1) 段" : "課堂錄音")
            a.url = f
            a.week = week
            if i == 0 {
                a.audioMarks = sorted
                a.duration = files.count == 1 ? duration : nil
            }
            out.append(a)
        }
        guard !sorted.isEmpty else { return out }
        out.append(Block(.h2, text: "時間軸"))
        var photoNo = 0
        for m in sorted {
            let tag = TimeTag.tag(m.t)
            switch m.kind {
            case "photo":
                photoNo += 1
                out.append(Block(.text, text: "\(tag) 簡報 \(photoNo)"))
                var img = Block(.image)
                img.photo = m.photo
                img.body = m.text          // 文字辨識結果（搜尋、交給 AI 用）
                out.append(img)
            case "star":
                var b = Block(.text, text: "\(tag) ★ 重點" + (m.text.isEmpty ? "" : "：\(m.text)"))
                b.highlight = true
                out.append(b)
            default:
                out.append(Block(.text, text: "\(tag) \(m.text)"))
            }
        }
        return out
    }

    @MainActor
    static func make(session s: ClassSession, files: [String], duration: Double, context: ModelContext) -> Note {
        var course: Project?
        if let cid = s.courseID {
            course = (try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == cid })))?.first
        }
        let week = ClassSchedule.week(termStart: course?.termStart, now: s.startedAt)
        let lesson = (course?.notes.filter { n in !n.isGone && n.blocksOrLegacy.contains { $0.type == .audio } }.count ?? 0) + 1
        let title = ClassSchedule.noteTitle(course: course?.name ?? s.courseName, date: s.startedAt, week: week, lesson: lesson)
        let bs = blocks(files: files, duration: duration, marks: s.marks, week: week)
        let n = Note(text: title)
        n.blocks = bs
        n.text = [title, bs.plainText].filter { !$0.isEmpty }.joined(separator: "\n")
        n.iconName = "emoji:books"
        n.createdAt = s.startedAt
        n.updatedAt = Date()
        n.project = course
        // 標題的「12/9」是上課日，不是期限：不要在離開編輯器時自動變待辦（作業／考試日期從貼回 AI 整理來）
        n.convertedToTodo = true
        n.photoFileNames = bs.filter { $0.type == .image }.compactMap(\.photo)
        n.kindRaw = n.photoFileNames.isEmpty ? "text" : "photo"
        context.insert(n)
        try? context.save()
        WidgetSync.refresh(context)
        return n
    }
}
