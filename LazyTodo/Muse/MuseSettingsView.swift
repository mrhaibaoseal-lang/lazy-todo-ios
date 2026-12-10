import SwiftUI
import SwiftData

/// 設定 → Muse 連接：貼 Worker 網址＋App token，之後每次打開 App 自動同步。
struct MuseSettingsView: View {
    @Environment(\.modelContext) private var context
    @ObservedObject private var sync = MuseSync.shared
    @State private var url = ""
    @State private var token = ""
    @State private var working = false
    @State private var message: String?
    @State private var confirmDisconnect = false

    var body: some View {
        Form {
            if sync.isConnected {
                connectedSection
            } else {
                connectSection
            }

            Section {
                Text("在 Muse 裡說「幫我把這週的作業加到 LazyTodo」「把畢製的拍攝日期表做成專案」「建一張外拍器材清單」「把交報告改到下週五」「我買完電池了」，Muse 會先放進收件匣，你下次打開 LazyTodo 就會自動套用。")
                Text("Muse 看得到你的待辦、最近筆記、專案、本月花費和器材庫（每次打開 App 時更新）。Muse 刪掉的筆記會在「最近刪除」放 30 天。")
            } header: {
                Text("怎麼用")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .navigationTitle("Muse 連接")
        .navigationBarTitleDisplayMode(.inline)
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        }
        .confirmationDialog("中斷連接？", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("中斷連接", role: .destructive) { sync.disconnect() }
        } message: {
            Text("App 會忘記 token，不再收 Muse 的東西。已經收進來的不會刪。")
        }
    }

    private var connectSection: some View {
        Section {
            TextField("Worker 網址（https://lazytodo-muse…workers.dev）", text: $url)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("muse.url")
            SecureField("App token（lta_ 開頭）", text: $token)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("muse.token")
            Button {
                working = true
                Task {
                    let err = await sync.connect(url: url, token: token, context: context)
                    working = false
                    if let err { message = err } else { token = ""; message = "連接成功 ✅" }
                }
            } label: {
                HStack {
                    Text(working ? "連接中…" : "連接並同步")
                    if working { Spacer(); ProgressView() }
                }
            }
            .disabled(working || url.isEmpty || token.isEmpty)
            .accessibilityIdentifier("muse.connect")
        } header: {
            Text("連接 Muse")
        } footer: {
            Text("網址和 token 在 Worker 的 /setup 頁（第一次設定時產生）。token 只存在這支手機的 Keychain。")
        }
    }

    private var connectedSection: some View {
        Group {
            Section {
                LabeledContent("Worker", value: sync.baseURL.replacingOccurrences(of: "https://", with: ""))
                LabeledContent("上次同步", value: sync.lastSync.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "還沒")
                LabeledContent("累計收進來", value: "\(sync.totalImported) 筆")
                if let e = sync.lastError {
                    Label(e, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.footnote)
                }
                Button {
                    Task { await sync.sync(context: context, force: true) }
                } label: {
                    HStack {
                        Text(sync.syncing ? "同步中…" : "立即同步")
                        if sync.syncing { Spacer(); ProgressView() }
                    }
                }
                .disabled(sync.syncing)
            } header: {
                Text("已連接 Muse")
            } footer: {
                Text("每次打開 App（回到前景）會自動同步：先收 Muse 放進來的東西，再更新給 Muse 看的唯讀內容。")
            }

            if !sync.lastImported.isEmpty {
                Section("上次收進來") {
                    ForEach(Array(sync.lastImported.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.footnote)
                    }
                }
            }

            Section {
                Button("中斷連接", role: .destructive) { confirmDisconnect = true }
            }
        }
    }
}
