import SwiftUI
import SwiftData

/// 專案卡：圖示、名稱、進度條、倒數。
struct ProjectCard: View {
    let project: Project

    private var countdown: (text: String, color: Color)? {
        guard let days = project.daysToDeadline, !project.finished else { return nil }
        if days < 0 { return ("已過 \(-days) 天", .red) }
        if days == 0 { return ("今天", .orange) }
        return ("還有 \(days) 天", days <= 7 ? .orange : Theme.secondary)
    }

    var body: some View {
        if project.isGone { EmptyView() } else { card }
    }

    private var card: some View {
        HStack(spacing: 14) {
            IconView(ref: project.icon, size: 52)
            VStack(alignment: .leading, spacing: 6) {
                Text(project.name).font(.headline).foregroundStyle(.white).lineLimit(1)
                ProgressView(value: project.progress)
                    .tint(Theme.accent)
                Text(subtitle).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
            }
            if let c = countdown {
                Text(c.text)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(c.color)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(c.color.opacity(0.16), in: Capsule())
            }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var subtitle: String {
        let ms = project.liveMilestones
        if ms.isEmpty { return "\(project.notes.count) 則筆記" }
        let next = project.nextMilestone.map { "下一步：\($0.title)" } ?? "里程碑都完成了"
        return "\(project.doneCount)/\(ms.count)・\(next)"
    }
}

/// 筆記頁上方橫滑的小專案卡：類型・倒數、名稱、進度條、下一步。
struct ProjectMiniCard: View {
    let project: Project

    var body: some View {
        if project.isGone { EmptyView() } else { card }
    }

    private var tag: String {
        var t = project.kind.name
        if !project.finished, let d = project.daysToDeadline {
            t += d < 0 ? "・已過 \(-d) 天" : (d == 0 ? "・今天" : "・還有 \(d) 天")
        }
        return t
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tag).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1)
            Text(project.name).font(.headline).foregroundStyle(.white).lineLimit(1)
            ProgressView(value: project.progress).tint(Theme.accent)
            Text(project.nextMilestone.map { "下一步：\($0.title)" } ?? (project.liveMilestones.isEmpty ? "\(project.notes.count) 則筆記" : "里程碑都完成了"))
                .font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
        }
        .padding(12)
        .frame(width: 190, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// 「全部專案」頁（從筆記頁專案列的「全部」進來）。
struct AllProjectsView: View {
    var body: some View {
        ScrollView {
            ProjectsListView().padding(.horizontal, 18).padding(.bottom, 32)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("專案")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 全部專案清單：進行中的專案（進度條、倒數），已完成的收起來。
struct ProjectsListView: View {
    @Query(sort: \Project.createdAt, order: .reverse) private var projects: [Project]
    @State private var showNew = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            let active = projects.filter { !$0.finished }
            let finished = projects.filter { $0.finished }

            if projects.isEmpty {
                VStack(spacing: 10) {
                    IconView(ref: IconRef.emoji("clapper"), size: 84)
                    Text("還沒有專案").font(.headline).foregroundStyle(.white)
                    Text("一部片、一門課、一趟旅行，都可以開一個專案，把筆記和日期表放在一起。")
                        .font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
            }

            ForEach(active) { p in
                NavigationLink { ProjectDetailView(project: p) } label: { ProjectCard(project: p) }
                    .buttonStyle(.plain)
            }

            Button { showNew = true } label: {
                Label("新專案", systemImage: "plus")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(.white)
            }

            if !finished.isEmpty {
                DisclosureGroup("已完成（\(finished.count)）") {
                    VStack(spacing: 10) {
                        ForEach(finished) { p in
                            NavigationLink { ProjectDetailView(project: p) } label: { ProjectCard(project: p) }
                                .buttonStyle(.plain)
                                .opacity(0.6)
                        }
                    }
                    .padding(.top, 8)
                }
                .foregroundStyle(Theme.secondary)
            }
        }
        .sheet(isPresented: $showNew) { NewProjectSheet() }
    }
}

/// 新增／編輯專案。
struct NewProjectSheet: View {
    var project: Project?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<Project> { $0.kindRaw == "course" }) private var courses: [Project]

    @State private var kind: ProjectKind = .film
    @State private var name = ""
    @State private var icon = ProjectKind.film.icon
    @State private var iconTouched = false
    @State private var hasStart = false
    @State private var startDate = Date()
    @State private var hasDeadline = false
    @State private var deadline = Date().addingTimeInterval(7 * 86400)
    @State private var courseID: UUID?
    @State private var remind7 = true
    @State private var remind1 = true
    @State private var overdueAlert = true
    @State private var showIconPicker = false
    @State private var loaded = false
    // 課程
    @State private var slots: [ClassSlot] = []
    @State private var slotDay = ClassSchedule.weekday(Date())
    @State private var slotStart = Calendar.current.date(bySettingHour: 9, minute: 10, second: 0, of: Date()) ?? Date()
    @State private var slotEnd = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var geminiURL = ""
    @State private var hasTerm = false
    @State private var termStart = Date()

    var body: some View {
        NavigationStack {
            Form {
                Section("類型") {
                    Picker("類型", selection: $kind) {
                        ForEach(ProjectKind.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: kind) { _, k in if !iconTouched { icon = k.icon } }
                }
                Section("名稱與圖示") {
                    TextField("例如《雨夜便利商店》、影像美學期末", text: $name)
                    Button { showIconPicker = true } label: {
                        HStack {
                            IconView(ref: icon, size: 40)
                            Text("更換圖示").foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("時間") {
                    Toggle("\(kind.startLabel)日期", isOn: $hasStart)
                    if hasStart { DatePicker("日期", selection: $startDate, displayedComponents: .date) }
                    Toggle("\(kind.deadlineLabel)期限", isOn: $hasDeadline)
                    if hasDeadline {
                        DatePicker("期限", selection: $deadline)
                        Toggle("前 7 天提醒", isOn: $remind7)
                        Toggle("前 1 天提醒", isOn: $remind1)
                    }
                }
                Section {
                    Toggle("逾期提醒", isOn: $overdueAlert)
                } footer: {
                    Text("里程碑過期未完成時，顯示在今日頁")
                }
                if kind == .course { courseSection }
                if kind != .course && !courses.isEmpty {
                    Section("屬於哪個課程（選填）") {
                        Picker("課程", selection: $courseID) {
                            Text("不屬於課程").tag(UUID?.none)
                            ForEach(courses) { c in Text(c.name).tag(Optional(c.id)) }
                        }
                    }
                }
            }
            .navigationTitle(project == nil ? "新專案" : "編輯專案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("儲存", action: save).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear(perform: load)
            .sheet(isPresented: $showIconPicker) { IconPickerSheet { icon = $0; iconTouched = true } }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var courseSection: some View {
        Section {
            ForEach(slots) { sl in Text(sl.text) }
                .onDelete { slots.remove(atOffsets: $0) }
            Picker("星期", selection: $slotDay) {
                ForEach(1...7, id: \.self) { Text(ClassSlot.weekdayNames[$0]).tag($0) }
            }
            DatePicker("開始", selection: $slotStart, displayedComponents: .hourAndMinute)
            DatePicker("結束", selection: $slotEnd, displayedComponents: .hourAndMinute)
            Button("加入這個時段") {
                let cal = Calendar.current
                let a = cal.component(.hour, from: slotStart) * 60 + cal.component(.minute, from: slotStart)
                let b = cal.component(.hour, from: slotEnd) * 60 + cal.component(.minute, from: slotEnd)
                let sl = ClassSlot(weekday: slotDay, start: min(a, b), end: max(a, b))
                if !slots.contains(sl) { slots.append(sl) }
            }
        } header: {
            Text("上課時段")
        } footer: {
            Text("按「上課」時會依現在時間自動選這門課。左滑刪除時段。")
        }
        Section {
            TextField("貼上 Gemini 筆記本的連結", text: $geminiURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Toggle("學期第 1 週", isOn: $hasTerm)
            if hasTerm { DatePicker("第 1 週是", selection: $termStart, displayedComponents: .date) }
        } header: {
            Text("Gemini 與週次")
        } footer: {
            Text("交給 AI 時可以一鍵打開這門課的 Gemini 筆記本；有第 1 週日期，筆記標題和檔名會寫「第 N 週／W13」。")
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let p = project else { return }
        slots = ClassSchedule.decode(p.classSlots)
        geminiURL = p.geminiURL ?? ""
        hasTerm = p.termStart != nil
        termStart = p.termStart ?? Date()
        kind = p.kind
        name = p.name
        icon = p.icon
        iconTouched = true
        hasStart = p.startDate != nil
        startDate = p.startDate ?? Date()
        hasDeadline = p.deadline != nil
        deadline = p.deadline ?? deadline
        courseID = p.courseID
        remind7 = p.remindDays.contains(7)
        remind1 = p.remindDays.contains(1)
        overdueAlert = p.overdueAlert
    }

    private func save() {
        let p: Project
        if let project { p = project } else {
            p = Project(name: name, kind: kind.rawValue, icon: icon)
            context.insert(p)
        }
        p.name = name.trimmingCharacters(in: .whitespaces)
        p.kindRaw = kind.rawValue
        p.icon = icon
        p.startLabel = kind.startLabel
        p.deadlineLabel = kind.deadlineLabel
        p.startDate = hasStart ? startDate : nil
        p.deadline = hasDeadline ? deadline : nil
        p.courseID = courseID
        p.remindDays = [remind7 ? 7 : nil, remind1 ? 1 : nil].compactMap { $0 }
        p.overdueAlert = overdueAlert
        if kind == .course {
            p.classSlots = ClassSchedule.encode(slots)
            let g = geminiURL.trimmingCharacters(in: .whitespacesAndNewlines)
            p.geminiURL = g.isEmpty ? nil : g
            p.termStart = hasTerm ? termStart : nil
        }
        try? context.save()
        ProjectOps.propagate(p, context: context)
        WidgetSync.refresh(context)
        Task { await ReviewScheduler.reschedule(context) }
        dismiss()
    }
}
