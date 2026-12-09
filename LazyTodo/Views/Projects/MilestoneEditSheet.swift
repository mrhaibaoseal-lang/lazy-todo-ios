import SwiftUI
import SwiftData

/// 新增／編輯里程碑：名稱、日期、時間、暫訂、圖示、建議範本、提醒；可刪除。
struct MilestoneEditSheet: View {
    let project: Project
    let milestone: Milestone?          // nil = 新增

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \UserTemplate.createdAt) private var userTemplates: [UserTemplate]

    @State private var title = ""
    @State private var date = Date()
    @State private var hasTime = false
    @State private var tentative = false
    @State private var icon = "emoji:calendar"
    @State private var templateID: String?
    @State private var remindEve = true
    @State private var remindDay = true
    @State private var showIcon = false
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Button { showIcon = true } label: { IconView(ref: icon, size: 34) }.buttonStyle(.plain)
                        TextField("例如：機位圖、拍攝日", text: $title)
                            .onChange(of: title) { _, t in
                                // 打名稱時自動挑圖示和範本（例如「機位」→機位圖、「劇本」→劇本範本）
                                guard milestone == nil else { return }
                                if let r = ScheduleRules.match(t) { icon = r.icon; templateID = r.templateID }
                            }
                    }
                }
                Section {
                    DatePicker("日期", selection: $date, displayedComponents: hasTime ? [.date, .hourAndMinute] : [.date])
                    Toggle("指定時間", isOn: $hasTime)
                    Toggle("暫訂（還沒確定）", isOn: $tentative)
                }
                Section("開始寫時用的範本") {
                    Picker("範本", selection: $templateID) {
                        Text("空白").tag(String?.none)
                        ForEach(NoteTemplate.all.filter { $0.id != "blank" }) { t in Text(t.name).tag(Optional(t.id)) }
                        ForEach(userTemplates) { u in Text(u.name).tag(Optional("u-\(u.id.uuidString)")) }
                    }
                }
                Section("提醒") {
                    Toggle("前一天 21:00", isOn: $remindEve)
                    Toggle("當天 9:00", isOn: $remindDay)
                }
                if milestone != nil {
                    Section {
                        Button("刪除這個里程碑", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(milestone == nil ? "新增里程碑" : "編輯里程碑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") { save() }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(isPresented: $showIcon) { IconPickerSheet { icon = $0 } }
            .confirmationDialog("刪除「\(title)」？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("刪除", role: .destructive) {
                    let m = milestone, ctx = context
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        guard let m, !m.isGone else { return }
                        CalendarSync.removeEvents(m.eventID.map { [$0] } ?? [])
                        ctx.delete(m)
                        try? ctx.save()
                        Task { await ReviewScheduler.reschedule(ctx) }
                    }
                }
            }
            .onAppear(perform: load)
        }
        .preferredColorScheme(.dark)
    }

    private func load() {
        guard let m = milestone else {
            date = Calendar.current.startOfDay(for: Date()).addingTimeInterval(86400)
            return
        }
        title = m.title
        date = m.date
        hasTime = m.hasTime
        tentative = m.tentative
        icon = m.icon
        templateID = m.templateID
        remindEve = m.remindEve
        remindDay = m.remindDay
    }

    private func save() {
        let m: Milestone
        if let existing = milestone {
            m = existing
        } else {
            m = Milestone(title: title, date: date)
            context.insert(m)
            m.project = project
        }
        let dateChanged = milestone != nil && m.date != date
        m.title = title.trimmingCharacters(in: .whitespaces)
        m.date = hasTime ? date : Calendar.current.startOfDay(for: date)
        m.hasTime = hasTime
        m.tentative = tentative
        m.icon = icon
        m.templateID = templateID
        m.remindEve = remindEve
        m.remindDay = remindDay
        if dateChanged { ProjectOps.milestoneMoved(m, context: context) }
        try? context.save()
        WidgetSync.refresh(context)
        let p = project, ctx = context
        Task {
            await ReviewScheduler.reschedule(ctx)
            if p.syncCalendar { await CalendarSync.sync(p, context: ctx) }
        }
        dismiss()
    }
}
