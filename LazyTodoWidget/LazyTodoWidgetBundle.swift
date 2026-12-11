import SwiftUI
import SwiftData
import WidgetKit
import AppIntents

// 小工具 target 唯一的 @main。
@main
struct LazyTodoWidgetBundle: WidgetBundle {
    var body: some Widget {
        WeekFocusWidget()
        MonthDeadlineWidget()
        AgendaWidget()
        TodayWidget()
        LatestNotesWidget()
        QuickAddWidget()
        ClassLiveActivity()
        if #available(iOS 18.0, *) {
            QuickAddControl()
            ClassControl()
        }
    }
}

// MARK: - 資料（小工具自己從 App Group 的 SwiftData 讀）

struct NoteSnap: Identifiable {
    let id: UUID
    let title: String
    let drawerName: String
    let colorKey: String
    let icon: String
    let thumb: String?
}

struct WidgetEntry: TimelineEntry {
    let date: Date
    let noAppGroup: Bool
    let todos: [String]
    let doneCount: Int
    let notes: [NoteSnap]
}

enum WidgetData {
    static func load() -> WidgetEntry {
        guard SharedStore.containerURL != nil else {
            return WidgetEntry(date: Date(), noAppGroup: true, todos: [], doneCount: 0, notes: [])
        }
        let ctx = ModelContext(Persistence.shared)
        let cal = Calendar.current
        let startToday = cal.startOfDay(for: Date())

        let all = (try? ctx.fetch(FetchDescriptor<TodoItem>(sortBy: [SortDescriptor(\.dueDate)]))) ?? []
        let today = all.filter { t in
            guard let d = t.dueDate else { return !t.isDone }
            return cal.isDateInToday(d) || (d < startToday && !t.isDone)
        }
        let open = today.filter { !$0.isDone }.map { $0.title }
        let done = today.filter { $0.isDone }.count

        var desc = FetchDescriptor<Note>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        desc.fetchLimit = 12
        let notes = ((try? ctx.fetch(desc)) ?? []).filter { !$0.archived }.prefix(3).map { n in
            NoteSnap(id: n.id,
                     title: n.headline.isEmpty ? "（無標題）" : n.headline,
                     drawerName: n.drawer?.name ?? "未分類",
                     colorKey: n.drawer?.colorKey ?? "gray",
                     icon: n.drawer?.icon ?? IconRef.uncategorized,
                     thumb: n.photoFileNames.first)
        }
        return WidgetEntry(date: Date(), noAppGroup: false, todos: open, doneCount: done, notes: Array(notes))
    }
}

struct DataProvider: TimelineProvider {
    func placeholder(in context: Context) -> WidgetEntry {
        WidgetEntry(date: Date(), noAppGroup: false, todos: ["交統計報告", "還朋友錢"], doneCount: 1,
                    notes: [NoteSnap(id: UUID(), title: "調光技巧", drawerName: "技巧", colorKey: "teal", icon: "emoji:magic_wand", thumb: nil)])
    }

    func getSnapshot(in context: Context, completion: @escaping (WidgetEntry) -> Void) {
        completion(WidgetData.load())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WidgetEntry>) -> Void) {
        let entry = WidgetData.load()
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60))))
    }
}

private let widgetBG = Color(red: 0.06, green: 0.06, blue: 0.07)

// MARK: - 今日待辦

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("今天").font(.headline).foregroundStyle(.white)
                Spacer()
                Text("\(entry.doneCount) 完成").font(.caption2).foregroundStyle(.white.opacity(0.5))
            }
            if entry.noAppGroup {
                Text("讀不到 App 資料").font(.caption).foregroundStyle(.red)
            } else if entry.todos.isEmpty {
                Spacer()
                Text("今天沒有待辦").font(.subheadline).foregroundStyle(.white.opacity(0.6))
                Spacer()
            } else {
                ForEach(Array(entry.todos.prefix(family == .systemSmall ? 3 : 4).enumerated()), id: \.offset) { _, t in
                    HStack(spacing: 6) {
                        Image(systemName: "circle").font(.caption).foregroundStyle(.orange)
                        Text(t).font(.subheadline).foregroundStyle(.white).lineLimit(1)
                    }
                }
                if entry.todos.count > (family == .systemSmall ? 3 : 4) {
                    Text("還有 \(entry.todos.count - (family == .systemSmall ? 3 : 4)) 件")
                        .font(.caption2).foregroundStyle(.white.opacity(0.5))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetURL(URL(string: "lazytodo://today"))
        .containerBackground(widgetBG, for: .widget)
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TodayWidget", provider: DataProvider()) { TodayWidgetView(entry: $0) }
            .configurationDisplayName("今日待辦")
            .description("今天要做的事")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - 最新筆記

struct NoteMini: View {
    let note: NoteSnap

    var body: some View {
        let tint = DrawerColor.color(for: note.colorKey)
        VStack(alignment: .leading, spacing: 4) {
            if let t = note.thumb, let img = PhotoStore.load(t, thumb: true) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 44)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            HStack(spacing: 4) {
                IconView(ref: note.icon, size: 14)
                Text(note.drawerName).font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(tint)
            Text(note.title).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(3)
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct LatestNotesView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WidgetEntry

    var body: some View {
        Group {
            if entry.noAppGroup {
                Text("讀不到 App 資料").font(.caption).foregroundStyle(.red)
            } else if entry.notes.isEmpty {
                Text("還沒有筆記").font(.subheadline).foregroundStyle(.white.opacity(0.6))
            } else if family == .systemSmall {
                if let n = entry.notes.first {
                    Link(destination: URL(string: "lazytodo://note/\(n.id.uuidString)")!) { NoteMini(note: n) }
                }
            } else {
                HStack(spacing: 8) {
                    ForEach(entry.notes) { n in
                        Link(destination: URL(string: "lazytodo://note/\(n.id.uuidString)")!) { NoteMini(note: n) }
                    }
                }
            }
        }
        .containerBackground(widgetBG, for: .widget)
    }
}

struct LatestNotesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LatestNotesWidget", provider: DataProvider()) { LatestNotesView(entry: $0) }
            .configurationDisplayName("最新筆記")
            .description("小：最新一則；中：最新三則。點了直接打開。")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - 快速輸入

struct QuickAddView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(Color.orange, in: Circle())
            Text("記一筆").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetURL(URL(string: "lazytodo://quick"))
        .containerBackground(widgetBG, for: .widget)
    }
}

struct QuickAddWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuickAddWidget", provider: DataProvider()) { _ in QuickAddView() }
            .configurationDisplayName("快速輸入")
            .description("一按就打開輸入框")
            .supportedFamilies([.systemSmall])
    }
}

// MARK: - 控制中心按鈕（iOS 18）：可以放進控制中心，也能綁到動作按鈕

@available(iOS 18.0, *)
struct QuickAddControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "QuickAddControl") {
            ControlWidgetButton(action: OpenURLIntent(URL(string: "lazytodo://quick")!)) {
                Label("記一筆", systemImage: "square.and.pencil")
            }
        }
        .displayName("記一筆")
        .description("打開懶人待辦的輸入框")
    }
}
