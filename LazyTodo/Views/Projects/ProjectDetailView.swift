import SwiftUI
import SwiftData

/// 專案總覽：倒數卡、進度環、直式時間軸、筆記分區、底部玻璃條。
struct ProjectDetailView: View {
    @Bindable var project: Project

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var userTemplates: [UserTemplate]
    @Query private var allProjects: [Project]
    @Query private var allMilestones: [Milestone]
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]

    @State private var showPaste = false
    @State private var showEdit = false
    @State private var editingNote: Note?
    @State private var viewingNote: Note?
    @State private var confirmDelete = false
    @State private var showPDFImporter = false
    @State private var importError: String?
    @State private var importing = false
    @State private var editingMilestone: Milestone?
    @State private var addingMilestone = false

    var body: some View {
        if project.isGone {
            Color.clear.onAppear { dismiss() }
        } else {
            mainBody
        }
    }

    private var mainBody: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    parentLabel
                    if project.deadline != nil { countdownCard }
                    miniCards
                    timeline
                    noteSections
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 160)   // 底部按鈕列不要擋到最後的內容
            }
            bottomBar
        }
        .background(Theme.bg.ignoresSafeArea())
        .onAppear(perform: fixMisfiledNotes)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showEdit = true } label: { Label("編輯專案", systemImage: "pencil") }
                    Button {
                        project.syncCalendar.toggle()
                        try? context.save()
                        Task { await CalendarSync.sync(project, context: context) }
                    } label: {
                        Label(project.syncCalendar ? "停止同步到行事曆" : "同步到行事曆", systemImage: "calendar.badge.plus")
                    }
                    Button {
                        project.finished.toggle()
                        try? context.save()
                        ProjectOps.propagate(project, context: context)
                        Task { await ReviewScheduler.reschedule(context) }
                    } label: {
                        Label(project.finished ? "重新開啟" : "標為完成", systemImage: "checkmark.seal")
                    }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("刪除專案", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .sheet(isPresented: $showPDFImporter) {
            PDFPicker { urls in
                showPDFImporter = false
                guard !urls.isEmpty else { return }
                importing = true
                Task {
                    let r = await PDFImport.handle(urls, project: project, context: context)
                    importing = false
                    importError = r.error
                    if let n = r.note, r.error == nil {
                        try? await Task.sleep(nanoseconds: 700_000_000)
                        viewingNote = n
                    }
                }
            }
        }
        .overlay { if importing { ProgressView("匯入 PDF…").padding(20).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16)) } }
        .alert("PDF 匯入失敗", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("好") { importError = nil }
        } message: { Text(importError ?? "") }
        .sheet(isPresented: $showPaste) { SchedulePasteSheet(project: project) }
        .sheet(isPresented: $showEdit) { NewProjectSheet(project: project) }
        .fullScreenCover(item: $editingNote) { NoteEditorView(note: $0) }
        .sheet(item: $viewingNote) { NoteDetailSheet(note: $0) }
        .sheet(item: $editingMilestone) { MilestoneEditSheet(project: project, milestone: $0) }
        .sheet(isPresented: $addingMilestone) { MilestoneEditSheet(project: project, milestone: nil) }
        .confirmationDialog("刪除這個專案？裡面的筆記會保留。", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("刪除專案", role: .destructive) {
                let p = project, ctx = context
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    guard !p.isGone else { return }
                    CalendarSync.removeEvents(p.milestones.compactMap(\.eventID))
                    ctx.delete(p)
                    try? ctx.save()
                    Task { await ReviewScheduler.reschedule(ctx) }
                }
            }
        }
    }

    // MARK: 區塊

    private var header: some View {
        HStack(spacing: 14) {
            IconView(ref: project.icon, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(project.name).font(.title2.weight(.bold))
                Text(project.kind.name + (project.finished ? "・已完成" : ""))
                    .font(.footnote).foregroundStyle(Theme.secondary)
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder private var parentLabel: some View {
        if let mid = project.sourceMilestoneID,
           let parent = allMilestones.first(where: { $0.id == mid })?.project {
            NavigationLink { ProjectDetailView(project: parent) } label: {
                Label("屬於《\(parent.name)》的里程碑", systemImage: "arrow.turn.up.left")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.purple.opacity(0.2), in: Capsule())
            }
        } else if project.sourceBlockID != nil {
            Label("由清單轉來，完成後那一行會自動打勾", systemImage: "link")
                .font(.footnote).foregroundStyle(Theme.secondary)
        }
    }

    private var countdownCard: some View {
        let days = project.daysToDeadline ?? 0
        let color: Color = days < 0 ? .red : (days <= 7 ? .orange : Theme.accent)
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(project.deadlineLabel)期限").font(.footnote).foregroundStyle(Theme.secondary)
                Text(project.deadline.map { DateText.mdE($0) } ?? "").font(.headline)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                Text(days < 0 ? "\(-days)" : "\(days)").font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(color)
                Text(days < 0 ? "天前" : (days == 0 ? "就是今天" : "天後")).font(.caption).foregroundStyle(color)
            }
        }
        .padding(16)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var miniCards: some View {
        let total = project.liveMilestones.count
        return HStack(spacing: 10) {
            mini(project.startLabel, project.startDate.map { DateText.md($0) } ?? "—")
            VStack(alignment: .leading, spacing: 6) {
                Text("待辦進度").font(.caption).foregroundStyle(Theme.secondary)
                HStack(spacing: 8) {
                    ZStack {
                        Circle().stroke(Theme.card2, lineWidth: 5)
                        Circle().trim(from: 0, to: project.progress)
                            .stroke(Theme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 30, height: 30)
                    Text(total == 0 ? "—" : "\(project.doneCount)/\(total)").font(.headline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            mini("目前階段", project.nextMilestone?.title ?? (total == 0 ? "—" : "完成"))
        }
    }

    private func mini(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption).foregroundStyle(Theme.secondary)
            Text(value).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: 時間軸

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("日期表").font(.title3.weight(.bold))
                Spacer()
                Button { addingMilestone = true } label: {
                    Label("新增", systemImage: "plus").font(.subheadline.weight(.semibold))
                }
            }
            if !project.milestones.isEmpty {
                Text("點一下可改名稱、日期；依日期自動排序").font(.caption).foregroundStyle(Theme.tertiary)
            }
            if project.milestones.isEmpty {
                Button { showPaste = true } label: {
                    VStack(spacing: 8) {
                        IconView(ref: "emoji:calendar", size: 56)
                        Text("貼上朋友傳的日期表").font(.headline)
                        Text("一次建好所有里程碑，各自有提醒").font(.footnote).foregroundStyle(Theme.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(24)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            let next = project.nextMilestone?.id
            ForEach(project.sortedMilestones) { m in
                milestoneRow(m, isNext: m.id == next)
            }
        }
    }

    private func milestoneRow(_ m: Milestone, isNext: Bool) -> some View {
        let isToday = Calendar.current.isDateInToday(m.date) && !m.done
        let linked = m.noteID.flatMap { id in project.notes.first { !$0.isGone && $0.id == id } }
        return HStack(alignment: .top, spacing: 12) {
            Button {
                m.done.toggle()
                m.doneAt = m.done ? Date() : nil
                try? context.save()
                WidgetSync.refresh(context)
                Task {
                    await ReviewScheduler.reschedule(context)
                }
            } label: {
                Image(systemName: m.done ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(m.done ? Theme.accent : Theme.tertiary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                titleBlock(m)
                if !m.done {
                    if let linked {
                        Button { open(linked) } label: {
                            Label("打開筆記", systemImage: "doc.text").font(.footnote.weight(.semibold))
                        }
                    } else if let tid = m.templateID,
                              let t = NoteTemplate.resolve(tid, user: userTemplates) {
                        Button { start(m) } label: {
                            Label(isToday ? "用「\(t.name)」開始寫" : "開始寫", systemImage: "square.and.pencil")
                                .font(.footnote.weight(.semibold))
                        }
                    } else {
                        Button { start(m) } label: {
                            Label("開始寫", systemImage: "square.and.pencil").font(.footnote.weight(.semibold))
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(isToday ? Color.orange.opacity(0.18) : Theme.card,
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(m.tentative && !m.done ? Color.yellow.opacity(0.7) : (isToday ? Color.orange : .clear),
                              style: StrokeStyle(lineWidth: 1.5, dash: m.tentative && !m.done ? [6, 4] : []))
        )
        .opacity(m.done ? 0.5 : 1)
    }

    @ViewBuilder private func titleBlock(_ m: Milestone) -> some View {
        let sub = m.projectID.flatMap { id in allProjects.first { $0.id == id } }
        let inner = VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                IconView(ref: m.icon, size: 26)
                Text(m.title).font(.headline).strikethrough(m.done)
                if m.tentative { Text("暫訂").font(.caption2.weight(.semibold)).foregroundStyle(.yellow) }
            }
            Text(DateText.mdE(m.date) + (m.hasTime ? " " + DateText.time(m.date) : ""))
                .font(.caption).foregroundStyle(Theme.secondary)
            if let sub {
                Label("專案 \(sub.doneCount)/\(sub.liveMilestones.count)・點開", systemImage: "folder.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(Color.purple)
            }
        }
        if let sub {
            NavigationLink { ProjectDetailView(project: sub) } label: { inner }.buttonStyle(.plain)
        } else {
            inner
                .contentShape(Rectangle())
                .onTapGesture { editingMilestone = m }
                .contextMenu {
                    Button { editingMilestone = m } label: { Label("編輯", systemImage: "pencil") }
                    Button {
                        _ = ProjectOps.convert(m, context: context)
                    } label: { Label("轉成專案", systemImage: "folder.badge.plus") }
                    Button(role: .destructive) {
                        let ctx = context
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            guard !m.isGone else { return }
                            CalendarSync.removeEvents(m.eventID.map { [$0] } ?? [])
                            ctx.delete(m)
                            try? ctx.save()
                            Task { await ReviewScheduler.reschedule(ctx) }
                        }
                    } label: { Label("刪除", systemImage: "trash") }
                }
        }
    }

    /// PDF 用檢視器開，其他筆記用編輯器開。
    private func open(_ n: Note) {
        if n.kindRaw == "pdf" || n.kindRaw == "url" { viewingNote = n } else { editingNote = n }
    }

    @ViewBuilder private func noteMenu(_ n: Note) -> some View {
        Menu("移到…區") {
            ForEach(Array(ProjectOps.sectionTitles(project.kind).enumerated()), id: \.offset) { idx, t in
                Button(t) { n.sectionOverride = idx; try? context.save() }
            }
            Button("自動分區") { n.sectionOverride = nil; try? context.save() }
        }
        Menu("連到日期表的里程碑") {
            ForEach(project.sortedMilestones) { m in
                Button((m.noteID == n.id ? "✓ " : "") + m.title) {
                    m.noteID = n.id
                    n.dueDate = n.dueDate ?? m.date
                    try? context.save()
                }
            }
        }
        if let m = project.liveMilestones.first(where: { $0.noteID == n.id }) {
            Button("取消連到「\(m.title)」") { m.noteID = nil; try? context.save() }
        }
        Button { n.project = nil; try? context.save() } label: {
            Label("移出專案", systemImage: "folder.badge.minus")
        }
        Button(role: .destructive) {
            let ctx = context
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NoteTrash.trash([n], in: ctx) }
        } label: { Label("刪除筆記", systemImage: "trash") }
    }

    private func start(_ m: Milestone) {
        editingNote = ProjectOps.startWriting(m, in: project, context: context,
                                              userTemplates: userTemplates, drawers: drawers)
    }

    // MARK: 筆記分區

    private var noteSections: some View {
        let kind = project.kind
        let titles = ProjectOps.sectionTitles(kind)
        let notes = project.notes.filter { !$0.isGone && !$0.archived }.sorted { $0.updatedAt > $1.updatedAt }
        return VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(titles.enumerated()), id: \.offset) { idx, title in
                let all = notes.filter { ProjectOps.section(for: $0, kind: kind) == idx }
                // 這區已經有 PDF（例如上傳的劇本、分鏡），就不再顯示空白的同類卡片
                let group = all.contains { $0.kindRaw == "pdf" } ? all.filter { !$0.isEmptyPlaceholder } : all
                if !group.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(title).font(.title3.weight(.bold))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(group) { n in
                                    Button { open(n) } label: {
                                        VStack(alignment: .leading, spacing: 8) {
                                            IconView(ref: n.iconName ?? n.drawer.displayIcon, size: 30)
                                            Text(n.headline).font(.subheadline.weight(.semibold)).lineLimit(3)
                                                .multilineTextAlignment(.leading)
                                        }
                                        .frame(width: 140, height: 110, alignment: .topLeading)
                                        .padding(12)
                                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu { noteMenu(n) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: 底部玻璃條

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button { showPaste = true } label: {
                Label(project.milestones.isEmpty ? "貼日期表" : "貼新版", systemImage: "doc.on.clipboard")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 10)
            }
            Menu {
                Button { showPDFImporter = true } label: { Label("匯入 PDF", systemImage: "doc.richtext") }
                Button { newNote(template: NoteTemplate.all.first { $0.id == "blank" }!) } label: { Label("空白筆記", systemImage: "doc") }
                ForEach(NoteTemplate.all.filter { $0.id != "blank" }) { t in
                    Button { newNote(template: t) } label: { Text(t.name) }
                }
            } label: {
                Image(systemName: "plus")
                    .font(.title3.weight(.bold))
                    .frame(width: 46, height: 46)
                    .background(Theme.accent, in: Circle())
                    .foregroundStyle(.white)
            }
            ShareLink(item: ProjectOps.report(project)) {
                Label("回報", systemImage: "paperplane")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
        .padding(8)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.bottom, 10)
    }

    /// 修正舊資料：拍片專案裡被誤分到「想去想吃」的筆記（例如器材單）搬回「拍片」。
    private func fixMisfiledNotes() {
        guard project.kind == .film, let film = drawers.first(where: { $0.name == "拍片" }) else { return }
        var changed = false
        for n in project.notes where n.drawer?.name == "想去想吃" {
            n.drawer = film
            changed = true
        }
        if changed { try? context.save() }
    }

    private func newNote(template: NoteTemplate) {
        editingNote = ProjectOps.createNote(template: template, title: "", project: project,
                                            context: context, drawers: drawers)
    }
}
