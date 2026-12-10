import SwiftUI

/// 設定頁的「AI」區段：本機 AI 狀態、各功能開關（預設全開）。
/// 和「連接」（Muse）是不同區段，這裡不碰 Muse。
struct AISettingsSection: View {
    @State private var status = LocalAI.status
    @State private var toggles: [AIFeature: Bool] = Dictionary(uniqueKeysWithValues: AIFeature.allCases.map { ($0, $0.isOn) })

    var body: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: status.isAvailable ? "sparkles" : "exclamationmark.circle")
                    .foregroundStyle(status.isAvailable ? .orange : .yellow)
                VStack(alignment: .leading, spacing: 2) {
                    Text(status.isAvailable ? "本機 AI：可以用" : "本機 AI：暫時不能用")
                    Text(status.reason).font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("settings.aiStatus")
            ForEach(AIFeature.allCases) { f in
                Toggle(isOn: Binding(get: { toggles[f] ?? true }, set: { toggles[f] = $0; f.isOn = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label(f.name, systemImage: f.icon)
                        if !status.isAvailable && !f.worksWithoutModel {
                            Text("要等本機 AI 可以用").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .tint(.orange)
            }
            AIExtraLinks()
        } header: {
            Text("AI")
        } footer: {
            Text("全部在手機上跑（Apple 本機模型），不用網路、不花錢、不上傳。AI 產生的東西都會先給你確認才存，原文不會被改掉。")
        }
        .onAppear { status = LocalAI.status }
    }
}

/// 之後的功能（提示詞庫等）在這裡加入口。
struct AIExtraLinks: View {
    var body: some View { EmptyView() }
}
