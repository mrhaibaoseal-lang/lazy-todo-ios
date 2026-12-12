import SwiftUI
import UIKit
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
    @State private var claudeURL: String?
    @State private var claudeOn: Bool?
    @State private var claudeWorking = false
    @State private var confirmClaudeOff = false
    @State private var confirmClaudeNew = false

    var body: some View {
        Form {
            if sync.isConnected {
                connectedSection
            } else {
                connectSection
            }

            Section {
                Text("在 Muse 或 Claude 裡說「幫我把這週的作業加到 LazyTodo」「把畢製的拍攝日期表做成專案」「建一張外拍器材清單」「把交報告改到下週五」「我買完電池了」，Muse 會先放進收件匣，你下次打開 LazyTodo 就會自動套用。")
                Text("Muse／Claude 看得到你的待辦、最近筆記、專案、本月花費和器材庫（每次打開 App 時更新）。AI 要刪東西一定先問你；你按了刪掉的筆記會在「最近刪除」放 30 天。")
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
            Text("App 會忘記 token，不再收 Muse 的東西。已經收進來的不會刪，還沒確認的 AI 修改會丟掉。")
        }
        .confirmationDialog("停用 Claude？", isPresented: $confirmClaudeOff, titleVisibility: .visible) {
            Button("停用 Claude", role: .destructive) { revokeClaude() }
        } message: {
            Text("Claude 的連接網址會立刻失效，Muse 不受影響。")
        }
        .confirmationDialog("換一組新的 Claude 網址？", isPresented: $confirmClaudeNew, titleVisibility: .visible) {
            Button("換新的") { makeClaudeURL() }
        } message: {
            Text("舊的網址會立刻失效，要到 Claude 把連接器的網址換成新的。")
        }
        .task {
            if sync.isConnected { claudeOn = await sync.claudeConnected() }
        }
    }

    private var claudeSection: some View {
        Section {
            if let claudeURL {
                Text(claudeURL)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
                    .lineLimit(3)
                Button("複製網址") {
                    UIPasteboard.general.string = claudeURL
                    message = "已複製。到 Claude 的「設定 → 連接器 → 新增自訂連接器」貼上。"
                }
                Text("這個網址就是鑰匙，只顯示這一次。不要貼到別的地方或傳給別人。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Button {
                if claudeOn == true && claudeURL == nil { confirmClaudeNew = true } else { makeClaudeURL() }
            } label: {
                HStack {
                    Text(claudeOn == true ? "換一組新的 Claude 網址" : "產生 Claude 連接網址")
                    if claudeWorking { Spacer(); ProgressView() }
                }
            }
            .disabled(claudeWorking)
            .accessibilityIdentifier("muse.claude.make")
            if claudeOn == true {
                Button("停用 Claude", role: .destructive) { confirmClaudeOff = true }
                    .disabled(claudeWorking)
            }
        } header: {
            Text("Claude")
        } footer: {
            Text("Claude 和 Muse 共用同一個收件匣和快照，但用自己的鑰匙，可以單獨停用。刪除、一次改超過 3 件、整篇換掉筆記內容，都會在今日頁等你按確認。")
        }
    }

    private func makeClaudeURL() {
        claudeWorking = true
        Task {
            switch await sync.makeClaudeURL() {
            case .success(let url):
                claudeURL = url
                claudeOn = true
            case .failure(let e):
                message = e.text
            }
            claudeWorking = false
        }
    }

    private func revokeClaude() {
        claudeWorking = true
        Task {
            if let err = await sync.revokeClaude() {
                message = err
            } else {
                claudeURL = nil
                claudeOn = false
                message = "已停用 Claude"
            }
            claudeWorking = false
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

            claudeSection

            MuseNoteShareSection()

            Section {
                Button("中斷連接", role: .destructive) { confirmDisconnect = true }
            }
        }
    }
}
