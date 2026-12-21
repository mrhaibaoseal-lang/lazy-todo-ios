import SwiftUI
import SwiftData
import UserNotifications
import UIKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Query private var notes: [Note]
    @Query private var todos: [TodoItem]
    @Query(filter: #Predicate<Note> { $0.archived }) private var archivedNotes: [Note]

    @State private var diag = Diagnostics()
    @State private var lastAction = ""
    @State private var reminderMessage = ""
    @State private var currentAppIcon: String? = UIApplication.shared.alternateIconName
    @Environment(\.modelContext) private var context
    @State private var backupURL: URL?
    @State private var exporting = false
    @State private var importingBackup = false
    @State private var backupMessage: String?
    @State private var showSpend = false
    @State private var showGear = false

    var body: some View {
        NavigationStack {
            Form {
                Section("內容") {
                    NavigationLink {
                        DrawerManagerView()
                    } label: {
                        IconLabel(title: "管理抽屜", ref: IconRef.emoji("bookmark_tabs"))
                    }
                    Button { showSpend = true } label: {
                        IconLabel(title: "花費與預算", ref: IconRef.emoji("money_bag"))
                    }
                    Button { showGear = true } label: {
                        IconLabel(title: "器材庫", ref: IconRef.emoji("movie_camera"))
                    }
                    NavigationLink {
                        ArchivedNotesView()
                    } label: {
                        IconLabel(title: "已收起的筆記（\(archivedNotes.count)）", ref: IconRef.emoji("clipboard"))
                    }
                    NavigationLink {
                        TrashView()
                    } label: {
                        Label("最近刪除（30 天內可救回）", systemImage: "trash")
                    }
                    LabeledContent("筆記", value: "\(notes.count) 則")
                    LabeledContent("待辦", value: "\(todos.count) 筆")
                    LabeledContent("照片用量", value: ByteCountFormatter.string(fromByteCount: Int64(PhotoStore.totalBytes()), countStyle: .file))
                    LabeledContent("上課錄音用量", value: ByteCountFormatter.string(fromByteCount: Int64(AudioStore.totalBytes()), countStyle: .file))
                }

                AISettingsSection()

                Section {
                    NavigationLink {
                        MuseSettingsView()
                    } label: {
                        HStack {
                            Label("Muse AI 連接", systemImage: "sparkles")
                            Spacer()
                            Text(MuseSync.shared.isConnected ? "已連接" : "未連接")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings.muse")
                    NavigationLink {
                        DesktopSyncView()
                    } label: {
                        HStack {
                            Label("電腦版", systemImage: "desktopcomputer")
                            Spacer()
                            Text(DesktopSync.shared.enabled ? "同步中" : "關閉")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings.desktop")
                } header: {
                    Text("連接")
                } footer: {
                    Text("Muse AI 可以幫你寫進待辦、筆記、清單、專案。電腦版可以在 Windows 上看全部內容。")
                }

                Section {
                    Button {
                        exporting = true
                        // 讓「匯出中」先畫出來再做
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            backupURL = Backup.export(context)
                            exporting = false
                            if backupURL == nil { backupMessage = "匯出失敗" }
                        }
                    } label: {
                        Label(exporting ? "匯出中…" : "匯出全部資料（含照片、PDF）", systemImage: "square.and.arrow.up.on.square")
                    }
                    .disabled(exporting)
                    Button { importingBackup = true } label: {
                        Label("從備份還原", systemImage: "arrow.down.doc")
                    }
                    NavigationLink {
                        AutoBackupListView()
                    } label: {
                        HStack {
                            Label("自動備份", systemImage: "clock.arrow.circlepath")
                            Spacer()
                            Text(AutoBackup.shared.items.first.map { AutoBackupListView.dateText($0.info.createdAt) } ?? "還沒有")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings.autoBackup")
                } header: {
                    Text("備份")
                } footer: {
                    Text("資料只存在這支手機（沒有雲端）。匯出的備份會自動存一份在「檔案」App →「我的 iPhone」→「金魚腦」→「金魚腦備份」，建議再傳到電腦。還原只會補回缺少的，不會覆蓋現有資料。")
                }
                .sheet(item: $backupURL) { ActivityView(items: [$0]) }
                .fileImporter(isPresented: $importingBackup, allowedContentTypes: [.json]) { result in
                    if case .success(let url) = result { backupMessage = Backup.restore(from: url, into: context) }
                }
                .alert(backupMessage ?? "", isPresented: Binding(get: { backupMessage != nil }, set: { if !$0 { backupMessage = nil } })) {
                    Button("好") { backupMessage = nil }
                }

                Section {
                    ForEach(appIconOptions, id: \.title) { opt in
                        Button {
                            UIApplication.shared.setAlternateIconName(opt.name) { _ in
                                DispatchQueue.main.async { currentAppIcon = UIApplication.shared.alternateIconName }
                            }
                        } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(opt.preview)
                                    .frame(width: 32, height: 32)
                                Text(opt.title).foregroundStyle(.primary)
                                Spacer()
                                if currentAppIcon == opt.name { Image(systemName: "checkmark").foregroundStyle(.orange) }
                            }
                        }
                    }
                } header: {
                    Text("App 圖示配色")
                }

                Section {
                    DiagRow(ok: diag.containerOK, title: "App Group 容器", detail: diag.containerDetail)
                    DiagRow(ok: diag.defaultsOK, title: "App Group UserDefaults 寫入讀回", detail: diag.defaultsDetail)
                    DiagRow(ok: diag.bundleOK, title: "Bundle ID", detail: diag.bundleID)
                    DiagRow(ok: diag.notifOK, title: "通知權限", detail: diag.notifDetail)
                    Button("重新檢查", action: reloadAll)
                } header: {
                    Text("診斷區")
                } footer: {
                    Text("App Group：\(SharedStore.appGroupID)\n預期 Bundle ID：\(Diagnostics.expectedBundleID)")
                }

                Section("通知測試") {
                    Button("10 秒後提醒我") {
                        Task {
                            reminderMessage = "處理中…"
                            reminderMessage = await NotificationHandler.shared.scheduleTestReminder()
                            refreshNotificationStatus()
                        }
                    }
                    if !reminderMessage.isEmpty {
                        Text(reminderMessage).font(.footnote)
                    }
                    Text("上次收到：\(lastAction.isEmpty ? "（還沒有）" : lastAction)")
                }
            }
            .navigationTitle("設定")
            .sheet(isPresented: $showSpend) { SpendView() }
            .sheet(isPresented: $showGear) { GearLibraryView() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onAppear(perform: reloadAll)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reloadAll() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NotificationHandler.didReceiveAction)) { _ in
            reloadAll()
        }
    }

    private var appIconOptions: [(title: String, name: String?, preview: AnyShapeStyle)] {
        [
            ("主色（琥珀金魚）", nil, AnyShapeStyle(LinearGradient(colors: [Color(red: 0.13, green: 0.15, blue: 0.29), Color(red: 0.02, green: 0.02, blue: 0.05)], startPoint: .topLeading, endPoint: .bottomTrailing))),
            ("深色", "AppIconDark", AnyShapeStyle(Color(red: 0.11, green: 0.11, blue: 0.12))),
            ("黑白", "AppIconMono", AnyShapeStyle(Color.black)),
        ]
    }

    private func reloadAll() {
        lastAction = SharedStore.loadLastAction()
        runDiagnostics()
    }

    private func runDiagnostics() {
        var d = Diagnostics()

        if let url = SharedStore.containerURL {
            d.containerOK = true
            d.containerDetail = url.path
        } else {
            d.containerOK = false
            d.containerDetail = "nil（簽名時 App Group 沒有帶到）"
        }

        if let defaults = SharedStore.defaults {
            let probe = UUID().uuidString
            defaults.set(probe, forKey: SharedStore.diagProbeKey)
            let readBack = defaults.string(forKey: SharedStore.diagProbeKey)
            d.defaultsOK = (readBack == probe)
            d.defaultsDetail = d.defaultsOK ? "寫入後讀回一致" : "讀回的值不一樣：\(readBack ?? "nil")"
        } else {
            d.defaultsOK = false
            d.defaultsDetail = "UserDefaults(suiteName:) 回傳 nil"
        }

        let bundleID = Bundle.main.bundleIdentifier ?? "（讀不到）"
        d.bundleID = bundleID
        d.bundleOK = (bundleID == Diagnostics.expectedBundleID)

        d.notifOK = diag.notifOK
        d.notifDetail = diag.notifDetail

        diag = d
        refreshNotificationStatus()
    }

    private func refreshNotificationStatus() {
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            switch settings.authorizationStatus {
            case .authorized:
                diag.notifOK = true; diag.notifDetail = "已允許"
            case .provisional:
                diag.notifOK = true; diag.notifDetail = "暫時允許（安靜送達）"
            case .ephemeral:
                diag.notifOK = true; diag.notifDetail = "暫時允許"
            case .denied:
                diag.notifOK = false; diag.notifDetail = "被拒絕（到 設定 > 通知 > 金魚腦 打開）"
            case .notDetermined:
                diag.notifOK = false; diag.notifDetail = "還沒問過（按「10 秒後提醒我」）"
            @unknown default:
                diag.notifOK = false; diag.notifDetail = "未知狀態"
            }
        }
    }
}

struct Diagnostics {
    static let expectedBundleID = "com.mrhai.lazytodo"

    var containerOK = false
    var containerDetail = "檢查中…"
    var defaultsOK = false
    var defaultsDetail = "檢查中…"
    var bundleOK = false
    var bundleID = "檢查中…"
    var notifOK = false
    var notifDetail = "檢查中…"
}

struct DiagRow: View {
    let ok: Bool
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(ok ? "✅" : "❌") \(title)")
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }
}

struct ArchivedNotesView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Note> { $0.archived }) private var notes: [Note]

    var body: some View {
        List {
            if notes.isEmpty {
                Text("沒有收起來的筆記。草稿放 3 天沒動，會問你還要不要，選「收起來」就會放在這裡。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(notes) { n in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n.headline.isEmpty ? "（無標題）" : n.headline).lineLimit(1)
                        Text(n.drawer.displayName).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("拿回來") {
                        n.archived = false
                        n.updatedAt = Date()
                        try? context.save()
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .navigationTitle("已收起")
    }
}

/// 最近刪除：30 天內可以拿回來，或永久刪除。
struct TrashView: View {
    @Environment(\.modelContext) private var context
    @State private var entries: [NoteTrash.Entry] = []
    @State private var confirmEmpty = false

    var body: some View {
        List {
            if entries.isEmpty {
                Text("沒有最近刪除的筆記。刪掉的筆記會在這裡放 30 天。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(entries) { e in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.note.text.components(separatedBy: "\n").first.flatMap { $0.isEmpty ? nil : $0 } ?? "（無標題）").lineLimit(1)
                        Text("刪除於 \(DateText.mdE(e.deletedAt))・還剩 \(max(0, 30 - (Calendar.current.dateComponents([.day], from: e.deletedAt, to: Date()).day ?? 0))) 天")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("拿回來") {
                        NoteTrash.restore(e, in: context)
                        entries = NoteTrash.entries()
                    }
                    .buttonStyle(.borderless)
                }
                .swipeActions {
                    Button(role: .destructive) {
                        NoteTrash.purge(e, in: context)
                        entries = NoteTrash.entries()
                    } label: { Label("永久刪除", systemImage: "trash") }
                }
            }
        }
        .navigationTitle("最近刪除")
        .toolbar {
            if !entries.isEmpty {
                Button("全部清掉") { confirmEmpty = true }
            }
        }
        .confirmationDialog("永久刪除全部 \(entries.count) 則？刪了就救不回來。", isPresented: $confirmEmpty, titleVisibility: .visible) {
            Button("永久刪除", role: .destructive) {
                for e in entries { NoteTrash.purge(e, in: context) }
                entries = NoteTrash.entries()
            }
        }
        .onAppear { entries = NoteTrash.entries() }
    }
}
