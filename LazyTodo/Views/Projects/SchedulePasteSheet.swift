import SwiftUI
import SwiftData
import PhotosUI

/// 貼上日期表 → 確認清單 → 建立里程碑。專案已經有里程碑時，改成列出「改了／新增／移除」。
struct SchedulePasteSheet: View {
    let project: Project

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var userTemplates: [UserTemplate]
    @Query(sort: \Drawer.sortIndex) private var drawers: [Drawer]

    @State private var text = ""
    @State private var entries: [DiffEntry] = []
    @State private var parsed = false
    @State private var remindEve = true
    @State private var remindDay = true
    @State private var prebuild = false
    @State private var photoItem: PhotosPickerItem?
    @State private var reading = false

    private var templates: [NoteTemplate] { NoteTemplate.all + userTemplates.compactMap { NoteTemplate.resolve("u-\($0.id.uuidString)", user: userTemplates) } }
    private var applyCount: Int { entries.filter { $0.include && $0.kind != .same }.count }
    private var isRepaste: Bool { !project.milestones.isEmpty }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if !parsed { inputArea } else { confirmList }
                    }
                    .padding(18)
                    .padding(.bottom, parsed ? 150 : 20)
                }
                if parsed { bottomBar }
            }
            .background(Theme.bg.ignoresSafeArea())
            .navigationTitle(isRepaste ? "貼上新版日期表" : "貼上日期表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                if parsed {
                    ToolbarItem(placement: .topBarTrailing) { Button("重貼") { parsed = false } }
                }
            }
            .onChange(of: photoItem) { _, item in readPhoto(item) }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: 輸入

    private var inputArea: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("把朋友在 LINE 傳的日期表貼進來，例如「暫訂12/15拍攝日／12/8 劇本／12/10分鏡」。")
                .font(.footnote).foregroundStyle(Theme.secondary)
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 180)
                .padding(10)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            HStack(spacing: 10) {
                Button {
                    if let s = UIPasteboard.general.string { text = s }
                } label: { Label("貼上剪貼簿", systemImage: "doc.on.clipboard") }
                    .buttonStyle(.bordered)
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label(reading ? "辨識中…" : "從截圖辨識", systemImage: "text.viewfinder")
                }
                .buttonStyle(.bordered)
                .disabled(reading)
            }
            Button(action: parse) {
                Text("解析").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 13)
                    .background(Theme.accent, in: Capsule()).foregroundStyle(.white)
            }
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func readPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        reading = true
        Task {
            if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                let t = await OCR.recognize(img)
                await MainActor.run { text = text.isEmpty ? t : text + "\n" + t }
            }
            await MainActor.run { reading = false; photoItem = nil }
        }
    }

    private func parse() {
        let items = ScheduleParser.parse(text)
        if isRepaste {
            entries = ScheduleDiff.diff(parsed: items, existing: project.liveMilestones)
        } else {
            entries = items.map { DiffEntry(kind: .new, parsed: $0, existing: nil, include: true) }
        }
        parsed = true
    }

    // MARK: 確認清單

    private var confirmList: some View {
        VStack(alignment: .leading, spacing: 12) {
            if entries.isEmpty {
                Text("沒有找到日期。回上一步改一下文字再試。").foregroundStyle(Theme.secondary)
            }
            if isRepaste {
                section("改了", .changed)
                section("新增", .new)
                section("對方沒寫了（預設不刪）", .removed)
                section("沒變", .same)
            } else {
                Text("確認一下，我認出這些：").font(.subheadline).foregroundStyle(Theme.secondary)
                ForEach($entries) { $e in row($e) }
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ kind: DiffKind) -> some View {
        if entries.contains(where: { $0.kind == kind }) {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary).padding(.top, 6)
            ForEach($entries) { $e in
                if e.kind == kind { row($e) }
            }
        }
    }

    private func row(_ e: Binding<DiffEntry>) -> some View {
        let p = e.wrappedValue.parsed
        let old = e.wrappedValue.existing
        let tentative = p?.tentative ?? old?.tentative ?? false
        let date = p?.date ?? old?.date ?? Date()
        let hasTime = p?.hasTime ?? old?.hasTime ?? false
        let title = p?.title ?? old?.title ?? ""
        let icon = p?.icon ?? old?.icon ?? "emoji:calendar"
        let kind = e.wrappedValue.kind
        return HStack(spacing: 12) {
            VStack(spacing: 0) {
                Text(DateText.md(date)).font(.subheadline.weight(.bold))
                Text(weekday(date)).font(.caption2)
            }
            .frame(width: 54, height: 54)
            .background(Theme.accent.opacity(0.22), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            IconView(ref: icon, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).lineLimit(2)
                HStack(spacing: 6) {
                    if tentative { tag("暫訂", .yellow) }
                    if hasTime { tag(DateText.time(date), .secondary) }
                    if kind == .changed, let old {
                        tag(old.title == title ? "原本 \(DateText.md(old.date))" : "原本「\(old.title)」\(DateText.md(old.date))", .orange)
                    }
                    if kind == .removed { tag("移除", .red) }
                    if kind != .removed, let p, p.templateID != nil, kind == .new {
                        Menu {
                            Button("不建議範本") { e.wrappedValue.parsed?.templateID = nil }
                            ForEach(templates) { t in
                                Button(t.name) { e.wrappedValue.parsed?.templateID = t.id }
                            }
                        } label: {
                            tag("用 \(templates.first { $0.id == p.templateID }?.name ?? "範本")", Theme.accent)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            if kind != .same {
                Button { e.wrappedValue.include.toggle() } label: {
                    Image(systemName: e.wrappedValue.include ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(e.wrappedValue.include ? Theme.accent : Theme.tertiary)
                }
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tentative ? Color.yellow.opacity(0.8) : .clear,
                              style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        )
        .opacity(kind == .same ? 0.55 : 1)
    }

    private func tag(_ s: String, _ c: Color) -> some View {
        Text(s).font(.caption2.weight(.semibold)).foregroundStyle(c)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(c.opacity(0.15), in: Capsule())
    }

    private func weekday(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_Hant_TW"); f.dateFormat = "EEE"
        return f.string(from: d)
    }

    // MARK: 底部玻璃條

    private var bottomBar: some View {
        VStack(spacing: 10) {
            HStack {
                Toggle("前一晚 21:00 提醒", isOn: $remindEve)
            }
            Toggle("當天 9:00 提醒", isOn: $remindDay)
            Toggle("先建好建議的筆記", isOn: $prebuild)
            Button(action: apply) {
                Text(isRepaste ? "套用 \(applyCount) 項變更" : "建立 \(applyCount) 個里程碑")
                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 13)
                    .background(
                        LinearGradient(colors: [Color(red: 0.55, green: 0.36, blue: 0.96), Theme.accent],
                                       startPoint: .leading, endPoint: .trailing),
                        in: Capsule())
                    .foregroundStyle(.white)
            }
            .disabled(applyCount == 0)
        }
        .font(.subheadline)
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    // MARK: 套用

    private func apply() {
        var created: [Milestone] = []
        for e in entries where e.include {
            switch e.kind {
            case .new:
                guard let p = e.parsed else { continue }
                let m = Milestone(title: p.title, date: p.date)
                m.hasTime = p.hasTime
                m.tentative = p.tentative
                m.icon = p.icon
                m.templateID = p.templateID
                m.remindEve = remindEve
                m.remindDay = remindDay
                context.insert(m)
                m.project = project
                created.append(m)
            case .changed:
                guard let p = e.parsed, let m = e.existing else { continue }
                m.title = p.title
                m.date = p.date
                m.hasTime = p.hasTime
                m.tentative = p.tentative
                ProjectOps.milestoneMoved(m, context: context)
            case .removed:
                if let m = e.existing {
                    CalendarSync.removeEvents(m.eventID.map { [$0] } ?? [])
                    context.delete(m)
                }
            case .same:
                break
            }
        }
        try? context.save()
        if prebuild {
            for m in created where m.templateID != nil && m.noteID == nil {
                _ = ProjectOps.startWriting(m, in: project, context: context, userTemplates: userTemplates, drawers: drawers)
            }
        }
        WidgetSync.refresh(context)
        Task {
            await ReviewScheduler.reschedule(context)
            if project.syncCalendar { await CalendarSync.sync(project, context: context) }
        }
        dismiss()
    }
}
