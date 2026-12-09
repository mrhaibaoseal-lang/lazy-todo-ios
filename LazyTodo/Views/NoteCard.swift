import SwiftUI

struct NoteCard: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: note.drawer.displayIcon).font(.caption2)
                Text(note.drawer.displayName).font(.caption2.weight(.semibold))
                Spacer(minLength: 0)
                if note.visited {
                    Image(systemName: "checkmark.circle.fill").font(.caption)
                }
            }
            .foregroundStyle(note.drawer.tint)

            if note.kindRaw == "url" {
                HStack(spacing: 4) {
                    Image(systemName: "link").font(.caption2)
                    Text(note.sourceName ?? "網址").font(.caption2)
                }
                .foregroundStyle(Theme.secondary)
            }

            Text(note.headline)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(3)
                .multilineTextAlignment(.leading)

            if !note.bodyText.isEmpty {
                Text(note.bodyText)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondary)
                    .lineLimit(7)
                    .multilineTextAlignment(.leading)
            }

            HStack(spacing: 6) {
                Text(DateText.relative(note.createdAt))
                if note.convertedToTodo {
                    Image(systemName: "checklist")
                }
            }
            .font(.caption2)
            .foregroundStyle(Theme.tertiary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(tint: note.drawer.tint)
    }
}

/// 抽屜小方塊（像專輯封面）。
struct DrawerTile: View {
    let drawer: Drawer
    var size: CGFloat = 104

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(
                        colors: [drawer.tint, drawer.tint.opacity(0.45)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: drawer.icon)
                    .font(.system(size: size * 0.34, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(12)
            }
            .frame(width: size, height: size)

            Text(drawer.name)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text("\(drawer.notes.count) 則")
                .font(.caption2)
                .foregroundStyle(Theme.secondary)
        }
        .frame(width: size, alignment: .leading)
    }
}
