import SwiftUI
import SwiftData

/// 今日頁：「Muse／Claude 想做這些，要你確認」。每行「執行／不要」，也可以全部一起。
/// 刪除、一次改很多、整篇換掉筆記內容、你在手機上改過的，都放這裡，按了才做。
struct MuseConfirmCard: View {
    @Environment(\.modelContext) private var context
    @ObservedObject private var sync = MuseSync.shared
    @State private var pending: [MusePendingConfirm] = []
    @State private var expanded = false
    @State private var note: String?
    @State private var working = false

    var body: some View {
        VStack {
            if !pending.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
                        Text("\(senders) 想做 \(pending.count) 件事，要你確認")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                        Spacer()
                    }
                    ForEach(shown) { p in row(p) }
                    if pending.count > 4 {
                        Button(expanded ? "收合" : "還有 \(pending.count - 4) 件") { expanded.toggle() }
                            .font(.footnote).foregroundStyle(.orange)
                    }
                    if pending.count > 1 {
                        HStack(spacing: 16) {
                            Button("全部執行") { run(pending) }
                                .foregroundStyle(.orange)
                            Button("全部不要") {
                                for p in pending { MuseConfirm.reject(p) }
                                note = nil
                                changed()
                            }
                            .foregroundStyle(Theme.secondary)
                        }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.plain)
                        .disabled(working)
                    }
                    if let note {
                        Text(note).font(.caption).foregroundStyle(.orange)
                    }
                }
                .padding(14)
                .background(Theme.card2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityIdentifier("today.museConfirmCard")
            }
        }
        .onAppear(perform: reload)
        .onChange(of: sync.activityTick) { _, _ in reload() }
    }

    private var shown: [MusePendingConfirm] { expanded ? pending : Array(pending.prefix(4)) }

    private var senders: String {
        let names = Set(pending.map(\.sourceName))
        return names.count == 1 ? names.first! : "Muse 和 Claude"
    }

    private func row(_ p: MusePendingConfirm) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(p.reasonText)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background((p.reason == "delete" ? Color.red : Color.orange).opacity(0.85), in: Capsule())
            VStack(alignment: .leading, spacing: 2) {
                Text("\(p.item.label ?? "修改")：\(p.name)")
                    .font(.footnote).foregroundStyle(.white).lineLimit(2)
                if let detail = detail(p) {
                    Text(detail).font(.caption).foregroundStyle(Theme.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            Button("執行") { run([p]) }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.orange)
                .buttonStyle(.plain)
                .disabled(working)
            Button("不要") {
                MuseConfirm.reject(p)
                changed()
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Theme.secondary)
            .buttonStyle(.plain)
            .disabled(working)
        }
    }

    /// 改成什麼（看得出來的才寫）。
    private func detail(_ p: MusePendingConfirm) -> String? {
        let i = p.item
        var parts: [String] = []
        let t = i.title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { parts.append("改名「\(t)」") }
        if let d = i.due { parts.append(d.isEmpty ? "清掉日期" : "日期 \(d)") }
        if let b = i.body, !b.isEmpty { parts.append("內容「\(b.prefix(30))\(b.count > 30 ? "…" : "")」") }
        return parts.isEmpty ? nil : parts.joined(separator: "，")
    }

    private func run(_ list: [MusePendingConfirm]) {
        working = true
        Task {
            var gone = 0
            for p in list {
                if !(await MuseConfirm.approve(p, in: context)) { gone += 1 }
            }
            note = gone > 0 ? "\(gone) 件已經不在了，略過" : nil
            working = false
            changed()
        }
    }

    private func changed() {
        reload()
        sync.activityTick += 1
    }

    private func reload() {
        pending = MuseConfirm.load()
    }
}
