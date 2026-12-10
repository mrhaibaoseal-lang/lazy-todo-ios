import SwiftUI
import SwiftData
import PhotosUI
import UIKit

/// 課堂模式（L1）：沒在上課時先選課 → 開始錄音；錄音中顯示大計時、波形、這堂收到的、★重點／拍簡報／打一句。
/// 可以收起來去滑別的 App，錄音不會停。
struct ClassFlowView: View {
    var preselect: UUID? = nil
    var onFinished: (Note) -> Void = { _ in }

    @ObservedObject private var rec = ClassRecorder.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Project> { $0.kindRaw == "course" }, sort: \Project.createdAt, order: .reverse)
    private var courses: [Project]

    @State private var chosen: UUID?
    @State private var newCourse = ""
    @State private var picked = false
    @State private var showCamera = false
    @State private var showLibrary = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var typing = false
    @State private var typed = ""
    @State private var confirmDiscard = false
    @State private var starFlash = false

    var body: some View {
        NavigationStack {
            Group {
                if rec.session == nil && !rec.finishing {
                    startForm
                } else {
                    recording
                }
            }
            .background(Theme.bg.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Label(rec.session == nil ? "關閉" : "收起來", systemImage: rec.session == nil ? "xmark" : "chevron.down")
                    }
                    .accessibilityIdentifier("class.close")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .preferredColorScheme(.dark)
        .alert(rec.error ?? "", isPresented: Binding(get: { rec.error != nil }, set: { if !$0 { rec.error = nil } })) {
            Button("好") { rec.error = nil }
        }
        .onAppear {
            if rec.openCamera { rec.openCamera = false; openCamera() }
        }
        .onChange(of: rec.openCamera) { _, v in
            if v { rec.openCamera = false; openCamera() }
        }
    }

    // MARK: - 選課、開始

    private var startForm: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("開始上課").font(.title2.weight(.bold))
                    Text("會在背景一直錄音：可以切到別的 App、滑 IG、鎖螢幕。上課中拍簡報、按 ★ 標重點，下課自動整理成一則筆記。")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
                .listRowBackground(Color.clear)
            }
            if !courses.isEmpty {
                Section("哪一門課") {
                    ForEach(courses.filter { !$0.finished }) { c in
                        Button { chosen = c.id } label: {
                            HStack {
                                IconView(ref: c.icon, size: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.name).foregroundStyle(.white)
                                    let slots = ClassSchedule.decode(c.classSlots)
                                    if !slots.isEmpty {
                                        Text(slots.map(\.text).joined(separator: "、") + (ClassSchedule.isNow(slots) ? "・現在" : ""))
                                            .font(.caption).foregroundStyle(Theme.secondary)
                                    }
                                }
                                Spacer()
                                if chosen == c.id { Image(systemName: "checkmark").foregroundStyle(.orange) }
                            }
                        }
                    }
                }
            }
            Section(courses.isEmpty ? "課名" : "或新增一門課") {
                TextField("例如 導演分析課", text: $newCourse)
                    .onChange(of: newCourse) { _, t in if !t.isEmpty { chosen = nil } }
                    .accessibilityIdentifier("class.newCourse")
            }
            Section {
                Button {
                    Task { await begin() }
                } label: {
                    Label("開始錄音", systemImage: "record.circle")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .tint(.orange)
                .accessibilityIdentifier("class.start")
            } footer: {
                Text("上課時段、Gemini 筆記本連結、學期第 1 週：在課程專案的「編輯專案」設定，之後會自動選課、檔名寫第幾週。")
            }
        }
        .scrollContentBackground(.hidden)
        .onAppear {
            guard !picked else { return }
            picked = true
            if let p = preselect { chosen = p; return }
            let list = courses.filter { !$0.finished }
            chosen = ClassSchedule.pick(list.map { ($0.id, ClassSchedule.decode($0.classSlots)) }) ?? list.first?.id
        }
    }

    private func begin() async {
        var course = courses.first { $0.id == chosen }
        let name = newCourse.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty {
            let p = Project(name: name, kind: ProjectKind.course.rawValue, icon: ProjectKind.course.icon)
            p.startLabel = ProjectKind.course.startLabel
            p.deadlineLabel = ProjectKind.course.deadlineLabel
            context.insert(p)
            try? context.save()
            course = p
        }
        await rec.start(courseID: course?.id, courseName: course?.name ?? "課堂")
    }

    // MARK: - 上課中

    private var recording: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text(rec.session?.courseName ?? "").font(.headline).foregroundStyle(Theme.secondary)
                HStack(spacing: 6) {
                    Circle().fill(rec.isRecording ? Color.red : Color.gray).frame(width: 9, height: 9)
                    Text(rec.finishing ? "整理錄音中…" : (rec.isRecording ? "錄音中" : "已暫停"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(rec.isRecording ? .red : Theme.secondary)
                }
                Text(TimeTag.format(rec.elapsed))
                    .font(.system(size: 58, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .accessibilityIdentifier("class.timer")
                waveform
                Text("可以切到別的 App、鎖螢幕，會繼續錄").font(.caption).foregroundStyle(Theme.tertiary)
            }
            .padding(.top, 8)

            collected

            Spacer(minLength: 0)

            HStack(alignment: .center, spacing: 28) {
                circleButton("star.fill", "★ 重點", size: 64, tint: .yellow) {
                    rec.addStar()
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    starFlash = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { starFlash = false }
                }
                .accessibilityIdentifier("class.star")
                circleButton("camera.fill", "拍簡報", size: 84, tint: .orange) { openCamera() }
                    .accessibilityIdentifier("class.camera")
                circleButton("text.cursor", "打一句", size: 64, tint: .white) { typed = ""; typing = true }
                    .accessibilityIdentifier("class.type")
            }
            .disabled(rec.finishing)
            .overlay(alignment: .top) {
                if starFlash { Text("記下了 ★").font(.caption.weight(.bold)).foregroundStyle(.yellow).offset(y: -26) }
            }

            HStack(spacing: 12) {
                Button {
                    if rec.isRecording { rec.pause() } else { rec.resume() }
                } label: {
                    Label(rec.isRecording ? "暫停" : "繼續錄", systemImage: rec.isRecording ? "pause.fill" : "record.circle")
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .glass(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .accessibilityIdentifier("class.pause")
                Button {
                    Task {
                        if let n = await rec.finish(context: context) {
                            dismiss()
                            onFinished(n)
                        }
                    }
                } label: {
                    Label("下課，結束", systemImage: "stop.fill")
                        .font(.body.weight(.bold))
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(Color.orange, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .foregroundStyle(.black)
                }
                .accessibilityIdentifier("class.finish")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .disabled(rec.finishing)
            .overlay { if rec.finishing { ProgressView() } }

            Button("不要這堂（刪掉錄音）", role: .destructive) { confirmDiscard = true }
                .font(.caption)
                .foregroundStyle(Theme.tertiary)
                .disabled(rec.finishing)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { img in rec.addPhoto(img) }.ignoresSafeArea()
        }
        .photosPicker(isPresented: $showLibrary, selection: $libraryItem, matching: .images)
        .onChange(of: libraryItem) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) { rec.addPhoto(img) }
                libraryItem = nil
            }
        }
        .alert("打一句", isPresented: $typing) {
            TextField("例如：期中考範圍到第 5 章", text: $typed)
            Button("取消", role: .cancel) {}
            Button("記下") { rec.addText(typed) }
        } message: {
            Text("會記下現在的錄音時間")
        }
        .confirmationDialog("不要這堂？錄音和這堂拍的照片都會刪掉。", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("刪掉", role: .destructive) { Task { await rec.discard(); dismiss() } }
        }
    }

    private var waveform: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(Array(rec.levels.enumerated()), id: \.offset) { _, l in
                Capsule()
                    .fill(rec.isRecording ? Color.orange : Color.gray.opacity(0.5))
                    .frame(width: 3, height: 4 + CGFloat(l) * 36)
            }
        }
        .frame(height: 42)
        .animation(.linear(duration: 0.2), value: rec.levels)
    }

    private var collected: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("這堂收到的").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary)
            let marks = (rec.session?.marks ?? []).sorted { $0.t > $1.t }
            if marks.isEmpty {
                Text("拍簡報、按 ★、打一句，都會記下錄音時間").font(.caption).foregroundStyle(Theme.tertiary)
                    .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(marks) { m in
                            markCard(m)
                                .contextMenu {
                                    Button(role: .destructive) { rec.removeMark(m.id) } label: { Label("刪除", systemImage: "trash") }
                                }
                        }
                    }
                }
                .frame(height: 96)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func markCard(_ m: ClassMark) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let p = m.photo {
                PhotoView(name: p)
                    .frame(width: 96, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                Text(m.kind == "star" ? "★ 重點" : m.text)
                    .font(.caption)
                    .foregroundStyle(m.kind == "star" ? .yellow : .white)
                    .lineLimit(3)
                    .frame(width: 96, height: 64, alignment: .topLeading)
            }
            Text(TimeTag.format(m.t)).font(.caption2.monospacedDigit()).foregroundStyle(Theme.secondary)
        }
        .padding(6)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func circleButton(_ icon: String, _ title: String, size: CGFloat, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: size, height: size)
                    .glass(Circle())
                Text(title).font(.caption).foregroundStyle(Theme.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    private func openCamera() {
        if UIImagePickerController.isSourceTypeAvailable(.camera) { showCamera = true } else { showLibrary = true }
    }
}

/// 今日頁最上面：上課中（或上次沒結束）的那條，點了回到課堂。
struct ClassActiveBanner: View {
    @ObservedObject private var rec = ClassRecorder.shared
    var onOpen: () -> Void

    var body: some View {
        if let s = rec.session {
            Button(action: onOpen) {
                HStack(spacing: 10) {
                    Image(systemName: rec.isRecording ? "record.circle.fill" : "pause.circle.fill")
                        .foregroundStyle(rec.isRecording ? .red : .orange)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rec.isRecording ? "上課錄音中・\(s.courseName)" : "上課錄音暫停中・\(s.courseName)")
                            .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        Text(rec.isRecording ? "點一下回到課堂" : "點一下繼續錄或下課整理")
                            .font(.caption).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    Text(TimeTag.format(rec.elapsed)).font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(.white)
                }
                .padding(12)
                .background(Color.red.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("class.banner")
        }
    }
}
