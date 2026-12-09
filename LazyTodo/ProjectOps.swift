import Foundation
import SwiftData
import EventKit

enum ProjectOps {
    /// 用範本在專案裡建一則筆記（歸進專案、依範本猜抽屜）。
    @MainActor
    static func createNote(template: NoteTemplate, title: String, project: Project?, context: ModelContext, drawers: [Drawer]) -> Note {
        let blocks = template.make()
        let note = Note(text: title)
        context.insert(note)
        note.blocks = blocks
        note.isScript = template.isScript
        note.project = project
        note.drawer = drawers.first { template.drawerNames.contains($0.name) }
        note.iconName = template.id == "blank" ? nil : template.icon
        note.text = [title, blocks.plainText].filter { !$0.isEmpty }.joined(separator: "\n")
        try? context.save()
        return note
    }

    /// 里程碑旁邊的「開始寫」：用建議的範本建一則筆記，歸進專案，連回這個里程碑。
    @MainActor
    static func startWriting(_ m: Milestone, in project: Project, context: ModelContext,
                             userTemplates: [UserTemplate], drawers: [Drawer]) -> Note {
        let template = NoteTemplate.resolve(m.templateID, user: userTemplates)
            ?? NoteTemplate.all.first { $0.id == "blank" }!
        let note = createNote(template: template, title: m.title, project: project, context: context, drawers: drawers)
        note.dueDate = m.date
        m.noteID = note.id
        try? context.save()
        return note
    }

    /// 里程碑轉成專案：名稱、圖示、期限沿用，兩邊互相連結。
    @MainActor
    static func convert(_ m: Milestone, context: ModelContext) -> Project {
        if let id = m.projectID,
           let p = (try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == id })))?.first { return p }
        let p = Project(name: m.title, kind: "blank", icon: m.icon)
        context.insert(p)
        p.deadline = m.date
        p.deadlineLabel = "期限"
        p.sourceMilestoneID = m.id
        m.projectID = p.id
        try? context.save()
        return p
    }

    /// 清單的一行轉成專案。
    @MainActor
    static func convert(block: inout Block, context: ModelContext) -> Project {
        let p = Project(name: block.text.isEmpty ? "新專案" : block.text, kind: "blank", icon: "emoji:memo")
        if let d = DateParser.parse(block.text)?.date { p.deadline = d; p.deadlineLabel = "期限" }
        context.insert(p)
        p.sourceBlockID = block.id
        block.projectID = p.id
        try? context.save()
        return p
    }

    /// 專案完成／日期改了，原本那一行跟著變：里程碑打勾、清單那行打勾、日期同步。
    @MainActor
    static func propagate(_ p: Project, context: ModelContext) {
        if let mid = p.sourceMilestoneID,
           let m = (try? context.fetch(FetchDescriptor<Milestone>(predicate: #Predicate { $0.id == mid })))?.first {
            if m.done != p.finished {
                m.done = p.finished
                m.doneAt = p.finished ? Date() : nil
            }
            if let d = p.deadline, !Calendar.current.isDate(d, equalTo: m.date, toGranularity: .day) {
                m.date = d
            }
        }
        if let bid = p.sourceBlockID {
            let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
            for n in notes {
                var bs = n.blocks
                var touched = false
                for i in bs.indices where bs[i].id == bid && bs[i].checked != p.finished {
                    bs[i].checked = p.finished
                    touched = true
                }
                if touched { n.blocks = bs }
            }
        }
        try? context.save()
    }

    /// 里程碑的日期改了，專案的期限跟著改。
    @MainActor
    static func milestoneMoved(_ m: Milestone, context: ModelContext) {
        guard let pid = m.projectID,
              let p = (try? context.fetch(FetchDescriptor<Project>(predicate: #Predicate { $0.id == pid })))?.first else { return }
        p.deadline = m.date
    }

    /// 回報到 LINE 的文字：✅ 完成、⏳ 下一個、⬜ 還沒做。
    static func report(_ p: Project) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_Hant_TW")
        df.dateFormat = "M/d"
        let next = p.nextMilestone?.id
        var lines = ["《\(p.name)》進度 \(p.doneCount)/\(p.milestones.count)"]
        for m in p.sortedMilestones {
            let mark = m.done ? "✅" : (m.id == next ? "⏳" : "⬜")
            lines.append("\(mark) \(df.string(from: m.date)) \(m.title)\(m.tentative ? "（暫訂）" : "")")
        }
        if let d = p.deadline, let days = p.daysToDeadline {
            lines.append("\(p.deadlineLabel)：\(df.string(from: d))（" + (days >= 0 ? "還有 \(days) 天" : "已過 \(-days) 天") + "）")
        }
        return lines.joined(separator: "\n")
    }

    /// 把筆記分到專案頁的區塊。
    static func section(for note: Note, kind: ProjectKind) -> Int {
        let blocks = note.blocks
        func has(_ t: BlockType) -> Bool { blocks.contains { $0.type == t } }
        if note.kindRaw == "pdf" {
            if kind == .film { return note.text.contains("分鏡") ? 1 : (note.text.contains("劇本") || note.text.contains("腳本") ? 0 : 3) }
            return kind == .course || kind == .blank || kind == .trip || kind == .app ? 2 : 0
        }
        if kind == .film {
            if note.isScript { return 0 }
            if has(.cameraPlan) || has(.storyboard) { return 1 }
            if has(.todo) { return 2 }
            return 3
        }
        if has(.todo) { return 1 }
        if note.kindRaw == "photo" || note.kindRaw == "url" { return 2 }
        return 0
    }

    static func sectionTitles(_ kind: ProjectKind) -> [String] {
        kind == .film ? ["劇本", "分鏡與機位圖", "待辦與器材", "靈感與參考"] : ["筆記", "待辦與清單", "參考資料"]
    }
}

/// 選擇性同步到 iPhone 行事曆（EventKit）。
enum CalendarSync {
    @MainActor
    static func sync(_ project: Project, context: ModelContext) async {
        let store = EKEventStore()
        let granted = (try? await store.requestFullAccessToEvents()) ?? false
        guard granted else { return }

        for m in project.milestones {
            let wanted = project.syncCalendar && !project.finished
            var event: EKEvent? = m.eventID.flatMap { store.event(withIdentifier: $0) }
            if !wanted {
                if let e = event { try? store.remove(e, span: .thisEvent) }
                m.eventID = nil
                continue
            }
            if event == nil {
                let e = EKEvent(eventStore: store)
                e.calendar = store.defaultCalendarForNewEvents
                event = e
            }
            guard let e = event else { continue }
            e.title = "《\(project.name)》\(m.title)" + (m.tentative ? "（暫訂）" : "")
            e.isAllDay = !m.hasTime
            e.startDate = m.date
            e.endDate = m.hasTime ? m.date.addingTimeInterval(3600) : m.date
            if (try? store.save(e, span: .thisEvent)) != nil { m.eventID = e.eventIdentifier }
        }
        try? context.save()
    }
}
