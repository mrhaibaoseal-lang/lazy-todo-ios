import SwiftUI
import SwiftData

/// 專案總覽（排版 v2）：倒數＋進度一張卡、日期表（日期在右邊、點一下可改）、有內容的筆記分區、右下角玻璃＋。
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
    @State private var handoff: HandoffPayload?
    @State private var pasteBack: PasteBackItem?
    @Environment(\.scenePhase) private var aiScenePhase
    @State private var editingNote: Note?
    @State private var viewingNote: Note?
    @State private var confirmDelete = false
    @State private var showPDFImporter = false
    @State private var importError: String?
    @State private var importing = false
    @State private var editingMilestone: Milestone?
    @State private var addingMilestone = false
    @State private var showClass = false
    @Environment(\.openURL) private var openLink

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
                    summaryCard
                    if project.kind == .course { courseActions }
                    ProjectBudgetCard(project: project)
                    timeline
                    noteSections
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 120)   // 右下角的＋不要擋到最後的內容
            }
            addButton
                .padding(.trailing, 18)
                .padding(.bottom, 34)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .background(Theme.bg.ignoresSafeArea())
        .onAppear(perform: fixMisfiledNotes)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: ProjectOps.report(project)) {
                    Text("回報 LINE").font(.subheadline.weight(.semibold))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showEdit = true } label: { Label("編輯專案", systemImage: "pencil") }
                    Button { handoff = Handoff.payload(project: project) } label: {
                        Label("交給 AI（Gemini／Muse…）", systemImage: "paperplane")
                    }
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
        .sheet(item: $handoff) { HandoffSheet(payload: $0) }
        .sheet(item: $pasteBack) { item in
            PasteBackSheet(record: item.record, text: item.text,
                           existingGear: PasteBackTarget.existingGear(noteID: item.record.noteID, in: context)) { blocks in
                PasteBackTarget.append(blocks, record: item.record, in: context)
            } onPrepend: { blocks in
                PasteBackTarget.append(blocks, record: item.record, atTop: true, in: context)
            }
        }
        .onChange(of: aiScenePhase) { _, phase in
            guard phase == .active, pasteBack == nil, let r = Handoff.pending(projectID: project.id), r.noteID == nil else { return }
            let text = UIPasteboard.general.string ?? ""
            if !text.isEmpty { pasteBack = PasteBackItem(record: r, text: text) }
        }
        .fullScreenCover(item: $editingNote) { NoteEditorView(note: $0) }
        .fullScreenCover(isPresented: $showClass) {
            ClassFlowView(preselect: project.id) { n in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { editingNote = n }
            }
        }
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

    /// 倒數＋進度縮成一張卡：進度環（2/5）＋「交片還有 N 天」＋日期。
    private var summaryCard: some View {
        let total = project.liveMilestones.count
        let days = project.daysToDeadline
        let color: Color = (days ?? 99) < 0 ? .red : ((days ?? 99) <= 7 ? .orange : Theme.accent)
        return HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Theme.card2, lineWidth: 6)
                Circle().trim(from: 0, to: project.progress)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(total == 0 ? "—" : "\(project.doneCount)/\(total)").font(.footnote.weight(.bold))
            }
            .frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 2) {
                if let days {
                    Text(days < 0 ? "\(project.deadlineLabel)已過" : "\(project.deadlineLabel)還有")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(days == 0 ? "今天" : "\(abs(days)) 天")
                            .font(.system(size: 26, weight: .heavy, design: .rounded)).foregroundStyle(color)
                        Text(project.deadline.map { DateText.mdE($0) } ?? "")
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    }
                } else {
                    Text("還沒設定\(project.deadlineLabel)期限").font(.footnote).foregroundStyle(Theme.secondary)
                    Text(project.nextMilestone.map { "下一步：\($0.title)" } ?? "—").font(.headline)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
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
            VStack(spacing: 0) {
                ForEach(Array(project.sortedMilestones.enumerated()), id: \.element.id) { i, m in
                    if i > 0 { Divider().overlay(Color.white.opacity(0.06)) }
                    milestoneRow(m, isNext: m.id == next)
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func milestoneRow(_ m: Milestone, isNext: Bool) -> some View {
        let isToday = Calendar.current.isDateInToday(m.date) && !m.done
        let overdue = overdueDays(m)
        let linked = m.noteID.flatMap { id in project.notes.first { !$0.isGone && $0.id == id } }
        return HStack(alignment: .top, spacing: 10) {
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
                    .font(.title3)
                    .foregroundStyle(m.done ? Theme.accent : (overdue != nil ? Color.red : (isToday ? Color.orange : Theme.tertiary)))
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
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(overdue != nil ? Color.red.opacity(0.18) : (isToday ? Color.orange.opacity(0.18) : Color.clear))
        .opacity(m.done ? 0.5 : 1)
    }

    /// 逾期天數（只在逾期提醒開著、已過期未完成時才有；今天到期不算逾期）。
    private func overdueDays(_ m: Milestone) -> Int? {
        guard project.overdueAlert, let d = m.overdueDays(), d > 0 else { return nil }
        return d
    }

    @ViewBuilder private func titleBlock(_ m: Milestone) -> some View {
        let sub = m.projectID.flatMap { id in allProjects.first { $0.id == id } }
        let inner = VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                IconView(ref: m.icon, size: 22)
                Text(m.title).font(.subheadline.weight(.semibold)).strikethrough(m.done).lineLimit(1)
                Spacer(minLength: 6)
                if m.tentative && !m.done {
                    Text("暫訂").font(.caption2.weight(.semibold)).foregroundStyle(.yellow)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.yellow.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                }
                Text(DateText.md(m.date) + (m.hasTime ? " " + DateText.time(m.date) : ""))
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(overdueDays(m) != nil ? Color.red : (Calendar.current.isDateInToday(m.date) && !m.done ? Color.orange : Theme.secondary))
            }
            if let d = overdueDays(m) {
                Text("逾期 \(d) 天").font(.caption.weight(.bold)).foregroundStyle(.red)
            }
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
    /// 課程：上課（背景錄音）、打開這門課的 Gemini 筆記本。
    private var courseActions: some View {
        HStack(spacing: 10) {
            Button { showClass = true } label: {
                Label(ClassRecorder.shared.session != nil ? "回到課堂" : "上課（錄音）", systemImage: "graduationcap.fill")
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color.orange, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .foregroundStyle(.black)
            }
            .accessibilityIdentifier("project.class")
            if let s = project.geminiURL, let u = URL(string: s) {
                Button { openLink(u) } label: {
                    Label("Gemini 筆記本", systemImage: "sparkle")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .glass(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(.white)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func open(_ n: Note) {
        if n.kindRaw == "pdf" || n.kindRaw == "url" { viewingNote = n } else { editingNote = n }
    }

    @ViewBuilder private func noteMenu(_ n: Note) -> some View {
        Menu {
            ForEach(Array(ProjectOps.sectionTitles(project.kind).enumerated()), id: \.offset) { idx, t in
                Button(t) { n.sectionOverride = idx; try? context.save() }
            }
            Button("自動分區") { n.sectionOverride = nil; try? context.save() }
        } label: { Label("移到…區", systemImage: "arrow.right.square") }
        Menu {
            ForEach(project.sortedMilestones) { m in
                Button((m.noteID == n.id ? "✓ " : "") + m.title) {
                    m.noteID = n.id
                    n.dueDate = n.dueDate ?? m.date
                    try? context.save()
                }
            }
        } label: { Label("連到日期表的里程碑", systemImage: "link") }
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
        // 拍片專案的劇本／分鏡還沒有內容時，合成一行虛線「待補」
        var missing: [String] = []
        if kind == .film {
            for idx in 0..<min(2, titles.count) {
                let all = notes.filter { ProjectOps.section(for: $0, kind: kind) == idx }
                if all.filter({ !$0.isEmptyPlaceholder }).isEmpty { missing.append(titles[idx]) }
            }
        }
        return VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(titles.enumerated()), id: \.offset) { idx, title in
                let all = notes.filter { ProjectOps.section(for: $0, kind: kind) == idx }
                // 這區已經有 PDF（例如上傳的劇本、分鏡），就不再顯示空白的同類卡片
                let group = all.contains { $0.kindRaw == "pdf" } ? all.filter { !$0.isEmptyPlaceholder } : all
                let isMissing = kind == .film && idx < 2 && group.filter({ !$0.isEmptyPlaceholder }).isEmpty
                if !group.isEmpty && !isMissing {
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
            if !missing.isEmpty {
                Menu { addMenuItems } label: {
                    HStack {
                        Image(systemName: "plus")
                        Text(missing.joined(separator: "、")).font(.subheadline)
                        Spacer()
                        Text("待補").font(.footnote)
                    }
                    .foregroundStyle(Theme.secondary)
                    .padding(14)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
                }
            }
        }
    }

    // MARK: 右下角玻璃＋

    @ViewBuilder private var addMenuItems: some View {
        Button { showPaste = true } label: {
            Label(project.milestones.isEmpty ? "貼日期表" : "貼新版日期表", systemImage: "doc.on.clipboard")
        }
        Button { showPDFImporter = true } label: { Label("匯入 PDF", systemImage: "doc.richtext") }
        Button { newNote(template: NoteTemplate.all.first { $0.id == "blank" }!) } label: { Label("空白筆記", systemImage: "doc") }
        ForEach(NoteTemplate.all.filter { $0.id != "blank" }) { t in
            Button { newNote(template: t) } label: { Text(t.name) }
        }
    }

    private var addButton: some View {
        Menu { addMenuItems } label: {
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(Theme.accent.opacity(0.92), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
                .shadow(color: .black.opacity(0.5), radius: 12, y: 6)
        }
        .accessibilityLabel("新增到專案")
    }

    /// 修正舊資料：拍片專案裡被誤分到「想去想吃」的筆記（例如器材單）搬回「拍片」。
    private func fixMisfiledNotes() {
        guard project.kind == .film, let film = drawers.with(.film) else { return }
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
