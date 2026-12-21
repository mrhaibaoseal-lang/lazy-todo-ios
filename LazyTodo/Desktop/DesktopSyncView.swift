import SwiftData
import SwiftUI

/// 設定 → 電腦版：同步開關、配對碼、已連線的電腦、從雲端補回。
struct DesktopSyncView: View {
    @Environment(\.modelContext) private var context
    @ObservedObject private var sync = DesktopSync.shared
    @ObservedObject private var muse = MuseSync.shared
    @State private var status: DesktopClient.Status?
    @State private var devices: [DesktopClient.Device] = []
    @State private var code: String?
    @State private var codeExpires = Date()
    @State private var pairing = false
    @State private var message: String?
    @State private var confirmRestore = false
    @State private var revoking: DesktopClient.Device?

    var body: some View {
        Form {
            if muse.isConnected {
                syncSection
                if !sync.blockedDeletes.isEmpty { deleteSection }
                if sync.enabled { pairSection }
                if !devices.isEmpty { deviceSection }
                restoreSection
            } else {
                Section {
                    Text("要先到「Muse AI 連接」連好 Worker，才能用電腦版。")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("電腦版")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: sync.lastSync) { await reload() }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        }
        .confirmationDialog("從雲端補回缺少的？", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("補回") { Task { message = await sync.restoreFromCloud(context: context) } }
        } message: {
            Text("只會補回手機沒有的，不會覆蓋或刪掉現在的資料。")
        }
        .confirmationDialog("停用這台電腦？", isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                            titleVisibility: .visible, presenting: revoking) { d in
            Button("停用「\(d.name)」", role: .destructive) {
                Task {
                    message = await sync.revoke(d.id)
                    await reload()
                }
            }
        } message: { _ in
            Text("那台電腦會立刻連不上，要用新的配對碼才能再連。")
        }
    }

    private var syncSection: some View {
        Section {
            Toggle("同步到電腦版", isOn: Binding(get: { sync.enabled }, set: { on in
                sync.setEnabled(on)
                code = nil
                if on { Task { await sync.sync(context: context) } }
            }))
            .accessibilityIdentifier("desktop.enabled")
            if sync.enabled {
                Toggle("行動網路也傳照片和 PDF", isOn: $sync.cellularFiles)
                LabeledContent("上次同步", value: sync.lastSync.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "還沒")
                if let p = sync.progress {
                    HStack {
                        Text(p)
                        Spacer()
                        ProgressView()
                    }
                } else {
                    Button("立即同步") { Task { await sync.sync(context: context) } }
                }
                if let e = sync.lastError { warning(e) }
                if let n = sync.fileNote { warning(n) }
                if !sync.lastSkipped.isEmpty { warning("有 \(sync.lastSkipped.count) 筆太大，雲端不收，只留在手機。") }
            }
            if let s = status {
                LabeledContent("雲端照片和 PDF") {
                    Text("\(bytes(s.fileBytes))／\(bytes(s.maxBytes))")
                        .foregroundStyle(s.fileBytes >= s.warnBytes ? Color.orange : Color.secondary)
                }
            }
        } header: {
            Text("同步")
        } footer: {
            Text("打開後，待辦、筆記、專案和照片、PDF 會上傳到你自己的 Cloudflare，電腦版從那裡讀。手機的資料是正本，課堂錄音不會上傳。關掉只是停止上傳，雲端已有的會留著。")
        }
    }

    private var deleteSection: some View {
        Section {
            DesktopDeleteChoices()
        } header: {
            Text("要你決定")
        }
    }

    private var pairSection: some View {
        Section {
            if let code {
                TimelineView(.periodic(from: .now, by: 1)) { t in
                    let left = max(0, Int(codeExpires.timeIntervalSince(t.date)))
                    VStack(spacing: 6) {
                        Text(left > 0 ? "\(code.prefix(3)) \(code.suffix(3))" : "已經過期")
                            .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(left > 0 ? Color.primary : Color.secondary)
                            .accessibilityIdentifier("desktop.code")
                        if left > 0 {
                            Text(String(format: "%d:%02d 後過期", left / 60, left % 60))
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
            }
            Button {
                pairing = true
                Task {
                    switch await sync.makePairCode() {
                    case .success(let c):
                        code = c
                        codeExpires = Date().addingTimeInterval(10 * 60)
                    case .failure(let e):
                        message = e.text
                    }
                    pairing = false
                }
            } label: {
                HStack {
                    Text(code == nil ? "產生配對碼" : "換一組配對碼")
                    if pairing { Spacer(); ProgressView() }
                }
            }
            .disabled(pairing)
        } header: {
            Text("連接電腦")
        } footer: {
            Text("在電腦版輸入這 6 個數字就連上了。只能用一次，不要給別人。")
        }
    }

    private var deviceSection: some View {
        Section("已連線的電腦") {
            ForEach(devices) { d in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.name)
                        Text("上次使用 " + date(d.lastSeen ?? d.createdAt))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("停用", role: .destructive) { revoking = d }
                        .buttonStyle(.borderless)
                }
            }
        }
    }

    private var restoreSection: some View {
        Section {
            Button(sync.restoring ? (sync.progress ?? "補回中…") : "從雲端補回缺少的") { confirmRestore = true }
                .disabled(sync.restoring)
        } footer: {
            Text("重裝或資料不見時用。補回時請讓 App 開著。")
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.orange)
            .font(.footnote)
    }

    private func bytes(_ n: Double) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }

    private func date(_ ms: Double) -> String {
        Date(timeIntervalSince1970: ms / 1000).formatted(date: .abbreviated, time: .shortened)
    }

    private func reload() async {
        guard muse.isConnected else { return }
        status = await sync.cloudStatus()
        devices = await sync.devices() ?? devices
    }
}

/// 手機少了很多筆：問要不要連雲端一起刪（今日頁和設定頁共用）。
struct DesktopDeleteChoices: View {
    @Environment(\.modelContext) private var context
    @ObservedObject private var sync = DesktopSync.shared
    @State private var confirm = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("手機少了 \(sync.blockedDeletes.count) 筆，要連雲端一起刪嗎？")
                .font(.subheadline.weight(.bold))
            Text("如果不是你刪的，請按「從雲端補回」。")
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 16) {
                Button("從雲端補回") { Task { message = await sync.restoreFromCloud(context: context) } }
                    .foregroundStyle(.orange)
                Button("一起刪") { confirm = true }
                    .foregroundStyle(.red)
                if sync.showDeleteCard {
                    Button("先不要") { sync.hideDeleteCard() }
                        .foregroundStyle(.secondary)
                }
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.borderless)
            .disabled(sync.restoring)
            if sync.restoring, let p = sync.progress {
                Text(p).font(.caption).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("從雲端刪掉 \(sync.blockedDeletes.count) 筆？", isPresented: $confirm, titleVisibility: .visible) {
            Button("一起刪", role: .destructive) { Task { await sync.confirmDeletes(context: context) } }
        } message: {
            Text("電腦版也會跟著不見。")
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            // 看完結果才同步：同步完這張卡片就會消失
            Button("好") {
                message = nil
                Task { await sync.sync(context: context) }
            }
        }
    }
}

/// 今日頁的卡片。
struct DesktopDeleteCard: View {
    var body: some View {
        DesktopDeleteChoices()
            .foregroundStyle(.white)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityIdentifier("today.desktopDeleteCard")
    }
}
