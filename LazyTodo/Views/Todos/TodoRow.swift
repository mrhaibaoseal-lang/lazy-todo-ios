import SwiftUI
import SwiftData

/// 待辦列：圓形勾選、標題、重要星號；下一行是時間／清單／重複／子項目／來源。
struct TodoRow: View {
    let todo: TodoItem
    let showDate: Bool
    let onToggle: () -> Void

    var body: some View {
        if todo.isGone { EmptyView() } else { row }
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: todo.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(todo.isDone ? Color.green : (todo.isFlagged ? Color.orange : Theme.secondary))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(todo.isDone ? "取消完成" : "完成")
            .accessibilityIdentifier("todo.toggle")

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(todo.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(todo.isDone ? Theme.tertiary : .white)
                        .strikethrough(todo.isDone)
                        .lineLimit(2)
                    if todo.isFlagged {
                        Image(systemName: "star.fill").font(.caption).foregroundStyle(.orange)
                    }
                }
                meta
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var meta: some View {
        let parts = metaItems
        if !parts.isEmpty {
            HStack(spacing: 10) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                    p
                }
            }
            .font(.caption)
        }
    }

    private var metaItems: [AnyView] {
        var items: [AnyView] = []
        if let d = todo.dueDate {
            var text = ""
            if showDate { text = DateText.relative(d) }
            if todo.hasTime { text += (text.isEmpty ? "" : " ") + DateText.time(d) }
            if !text.isEmpty {
                items.append(AnyView(Text(text).foregroundStyle(todo.isOverdue ? Color.red : Theme.secondary)))
            }
        }
        if let l = todo.list {
            items.append(AnyView(
                HStack(spacing: 4) {
                    Circle().fill(DrawerColor.color(for: l.colorKey)).frame(width: 7, height: 7)
                    Text(l.name).foregroundStyle(Theme.secondary)
                }
            ))
        }
        if todo.rule.isRepeating {
            items.append(AnyView(Label(todo.rule.label, systemImage: "repeat").labelStyle(.titleAndIcon).foregroundStyle(Theme.secondary)))
        }
        let subs = todo.subtasks
        if !subs.isEmpty {
            let done = subs.filter { $0.done }.count
            items.append(AnyView(Label("\(done)/\(subs.count)", systemImage: "checklist").foregroundStyle(Theme.secondary)))
        }
        if todo.sourceNoteID != nil || todo.projectID != nil {
            items.append(AnyView(Image(systemName: "arrow.up.right").foregroundStyle(Theme.secondary)))
        }
        return items
    }
}
