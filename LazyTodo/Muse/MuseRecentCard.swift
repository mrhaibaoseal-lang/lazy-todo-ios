import SwiftUI
import SwiftData

/// 今日頁最上面：「Muse 剛幫你加了 N 件」，每行可以復原；右上收起；24 小時後自動消失。
struct MuseRecentCard: View {
    @Environment(\.modelContext) private var context
    @ObservedObject private var sync = MuseSync.shared
    @State private var records: [MuseRecord] = []
    @State private var expanded = false
    @State private var failed: String?

    var body: some View {
        VStack {
            if !records.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: "sparkles").foregroundStyle(.orange)
                        Text(title)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                        Spacer()
                        Button {
                            MuseActivity.dismissAll()
                            reload()
                            sync.activityTick += 1
                        } label: {
                            Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Theme.secondary)
                                .frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("收起 Muse 卡片")
                    }
                    ForEach(shown) { r in row(r) }
                    if records.count > 4 {
                        Button(expanded ? "收合" : "還有 \(records.count - 4) 件") { expanded.toggle() }
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    if let failed {
                        Text(failed).font(.caption).foregroundStyle(.orange)
                    }
                }
                .padding(14)
                .background(Theme.card2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityIdentifier("today.museCard")
            }
        }
        .onAppear(perform: reload)
        .onChange(of: sync.activityTick) { _, _ in reload() }
    }

    /// 電腦版送來的是你自己改的，不要寫成 AI。
    private var title: String {
        let desktop = records.filter { $0.source == "desktop" }.count
        if desktop == records.count { return "電腦版剛改了 \(records.count) 件" }
        return desktop == 0 ? "AI 剛幫你加了 \(records.count) 件" : "AI 和電腦版剛改了 \(records.count) 件"
    }

    private var shown: [MuseRecord] { expanded ? records : Array(records.prefix(4)) }

    private func row(_ r: MuseRecord) -> some View {
        HStack(spacing: 8) {
            Text(tag(r.kind))
                .font(.caption2.weight(.bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color.orange.opacity(0.85), in: Capsule())
            Text(line(r)).font(.footnote).foregroundStyle(.white).lineLimit(2)
            Spacer(minLength: 0)
            if r.undo.canUndo {
                Button("復原") {
                    if MuseActivity.undo(r, in: context) { failed = nil } else { failed = "這件已經被改過或刪掉，沒辦法復原" }
                    reload()
                    sync.activityTick += 1
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.secondary)
                .buttonStyle(.plain)
            }
        }
    }

    private func tag(_ kind: String) -> String {
        kind == "action" ? "修改" : MuseSync.kindName(kind)
    }

    /// 種類已經在標籤上了，行內只留名稱。
    private func line(_ r: MuseRecord) -> String {
        let prefix = MuseSync.kindName(r.kind) + "："
        return r.line.hasPrefix(prefix) ? String(r.line.dropFirst(prefix.count)) : r.line
    }

    private func reload() {
        records = MuseActivity.visible().reversed()
    }
}
