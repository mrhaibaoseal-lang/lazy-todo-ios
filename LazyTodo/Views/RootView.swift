import SwiftUI
import SwiftData

struct RootView: View {
    @StateObject private var router = AppRouter()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context
    @State private var openedNote: Note?

    var body: some View {
        TabView(selection: $router.tab) {
            TodayView()
                .tabItem { Label("今日", systemImage: "sun.max.fill") }
                .tag(AppRouter.today)
            TodosView()
                .tabItem { Label("待辦", systemImage: "checklist") }
                .tag(AppRouter.todos)
            CalendarView()
                .tabItem { Label("行事曆", systemImage: "calendar") }
                .tag(AppRouter.calendar)
            NotesView()
                .tabItem { Label("筆記", systemImage: "square.grid.2x2.fill") }
                .tag(AppRouter.notes)
        }
        .tint(.orange)
        .environmentObject(router)
        .onOpenURL(perform: handle)
        .onChange(of: scenePhase) { _, phase in
            // 回到背景或回到前景時，重排回顧提醒（日期前提醒、拍片前一天、草稿）
            if phase == .active || phase == .background {
                Task { await ReviewScheduler.reschedule(context) }
            }
            if phase == .active {
                Task { await Capture.finishPendingPDFOCR(in: context) }
            }
        }
        .sheet(item: $openedNote) { NoteDetailSheet(note: $0) }
    }

    private func handle(_ url: URL) {
        if url.isFileURL {
            guard url.pathExtension.lowercased() == "pdf" else { return }
            Task {
                if case .success(let note) = await PDFImport.importFile(url, context: context) {
                    router.tab = AppRouter.notes
                    openedNote = note
                }
            }
            return
        }
        guard url.scheme == "lazytodo" else { return }
        switch url.host {
        case "quick":
            router.tab = AppRouter.today
            router.quickTick += 1
        case "today":
            router.tab = AppRouter.today
        case "todos":
            router.tab = AppRouter.todos
        case "calendar":
            router.tab = AppRouter.calendar
        case "note":
            if let id = UUID(uuidString: url.lastPathComponent) {
                router.tab = AppRouter.notes
                openedNote = (try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })))?.first
            }
        default:
            break
        }
    }
}
