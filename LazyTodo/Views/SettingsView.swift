import SwiftUI
import SwiftData
import UserNotifications
import UIKit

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

    var body: some View {
        NavigationStack {
            Form {
                Section("內容") {
                    NavigationLink {
                        DrawerManagerView()
                    } label: {
                        IconLabel(title: "管理抽屜", ref: IconRef.emoji("bookmark_tabs"))
                    }
                    NavigationLink {
                        ArchivedNotesView()
                    } label: {
                        IconLabel(title: "已收起的筆記（\(archivedNotes.count)）", ref: IconRef.emoji("clipboard"))
                    }
                    LabeledContent("筆記", value: "\(notes.count) 則")
                    LabeledContent("待辦", value: "\(todos.count) 筆")
                    LabeledContent("照片用量", value: ByteCountFormatter.string(fromByteCount: Int64(PhotoStore.totalBytes()), countStyle: .file))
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
            ("主色（靛藍）", nil, AnyShapeStyle(LinearGradient(colors: [Color(red: 0.49, green: 0.49, blue: 0.96), Color(red: 0.26, green: 0.22, blue: 0.79)], startPoint: .topLeading, endPoint: .bottomTrailing))),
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
                diag.notifOK = false; diag.notifDetail = "被拒絕（到 設定 > 通知 > 懶人待辦 打開）"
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
