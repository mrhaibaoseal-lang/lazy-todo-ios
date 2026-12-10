import SwiftUI
import SwiftData

/// 筆記最上方的 AI 整理區塊：可收起；抓到的待辦一件件「加入待辦」或「全部加入」。
/// 刪除走一般區塊的刪除（長按／選取）。
struct AISummaryBlockView: View {
    @Binding var block: Block
    @Environment(\.modelContext) private var context

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.snappy) { block.collapsed.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").foregroundStyle(.orange)
                    Text(block.text).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    Spacer()
                    Image(systemName: block.collapsed ? "chevron.down" : "chevron.up")
                        .font(.caption).foregroundStyle(Theme.secondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("aiSummary.header")

            if !block.collapsed {
                if !block.body.isEmpty {
                    Text(block.body)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.9))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(block.children.indices, id: \.self) { i in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: block.children[i].checked ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(block.children[i].checked ? Color.green : Theme.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(block.children[i].text).font(.subheadline).foregroundStyle(.white)
                            if let w = block.children[i].url, !w.isEmpty {
                                Text(w).font(.caption).foregroundStyle(Theme.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        if block.children[i].checked {
                            Text("已加入").font(.caption).foregroundStyle(Theme.tertiary)
                        } else {
                            Button("加入待辦") { add(i) }
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.orange)
                                .buttonStyle(.plain)
                        }
                    }
                }
                if block.children.filter({ !$0.checked }).count > 1 {
                    Button {
                        for i in block.children.indices where !block.children[i].checked { add(i) }
                    } label: {
                        Label("全部加入待辦", systemImage: "plus.circle.fill").font(.footnote.weight(.bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("aiSummary.addAll")
                }
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.orange.opacity(0.35), lineWidth: 0.5))
    }

    private func add(_ i: Int) {
        guard block.children.indices.contains(i), !block.children[i].checked else { return }
        if NoteTidy.addTodo(block.children[i], noteID: nil, in: context) != nil {
            block.children[i].checked = true
            WidgetSync.refresh(context)
            Task { await ReviewScheduler.reschedule(context) }
        }
    }
}
