import SwiftUI
import SwiftData

struct RootView: View {
    @StateObject private var router = AppRouter()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context
    @State private var openedNote: Note?
    @State private var openedTodo: TodoItem?
    @State private var openedProject: Project?
    @State private var classNote: Note?
    @ObservedObject private var rec = ClassRecorder.shared
    @ObservedObject private var autoBackup = AutoBackup.shared
    @State private var backupRestoreMessage: String?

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
            // 小工具上打勾的待辦：先補做重複待辦的下一次，下面重排提醒才會算進去
            if phase == .active { TodoOps.applyWidgetToggles(context) }
            // 回到背景或回到前景時，重排回顧提醒（日期前提醒、拍片前一天、草稿）
            if phase == .active || phase == .background {
                Task { await ReviewScheduler.reschedule(context) }
            }
            if phase == .active {
                Task { await Capture.finishPendingPDFOCR(in: context) }
                // Muse 橋接：收件匣拉下來套用＋ack，再上傳唯讀快照（沒連接就什麼都不做）
                Task { await MuseSync.shared.sync(context: context) }
            }
            if phase == .background {
                // 先備份（有新版還沒裝、或今天還沒備份），再做其他事
                AutoBackup.shared.onBackground(context)
                MuseSync.shared.uploadSnapshotOnLeave(context: context)
            }
            if phase == .active {
                // 查 GitHub 有沒有新版：有就先備份一份並提醒（20 分鐘內查過就跳過）
                Task { await AutoBackup.shared.checkForUpdate(context) }
            }
        }
        .task {
            // 更新完第一次打開：和更新前的備份比筆數，少很多就問要不要補回
            AutoBackup.shared.checkDataAfterLaunch(context)
            TodoOps.applyWidgetToggles(context)
            await MuseSync.shared.sync(context: context)
        }
        .fullScreenCover(isPresented: $rec.showUI) {
            ClassFlowView(preselect: rec.preselectCourse) { note in
                // 下課：等課堂畫面收起來，再打開剛建好的筆記
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { classNote = note }
            }
        }
        .fullScreenCover(item: $classNote) { NoteEditorView(note: $0) }
        .sheet(item: $openedNote) { NoteDetailSheet(note: $0) }
        .sheet(item: $openedTodo) { TodoDetailSheet(todo: $0) }
        .sheet(item: $openedProject) { p in NavigationStack { ProjectDetailView(project: p) }.preferredColorScheme(.dark) }
        .alert(item: $autoBackup.notice) { notice in backupAlert(notice) }
        .alert(backupRestoreMessage ?? "", isPresented: Binding(get: { backupRestoreMessage != nil }, set: { if !$0 { backupRestoreMessage = nil } })) {
            Button("好") { backupRestoreMessage = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: NotificationHandler.openItem)) { n in
            openFromNotification(n.userInfo as? [String: String] ?? [:])
        }
    }

    /// 點通知打開對應的東西（待辦 → 待辦詳情、筆記 → 筆記、里程碑 → 專案）。
    private func openFromNotification(_ info: [String: String]) {
        if let s = info["todoID"], let id = UUID(uuidString: s),
           let t = (try? context.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.id == id })))?.first {
            router.tab = AppRouter.todos
            openedTodo = t
        } else if let s = info["noteID"], let id = UUID(uuidString: s),
                  let n = (try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })))?.first {
            router.tab = AppRouter.notes
            openedNote = n
        } else if let s = info["milestoneID"], let id = UUID(uuidString: s),
                  let m = (try? context.fetch(FetchDescriptor<Milestone>(predicate: #Predicate { $0.id == id })))?.first,
                  let p = m.project {
            openedProject = p
        }
    }

    private func backupAlert(_ notice: AutoBackup.Notice) -> Alert {
        let df = DateFormatter()
        df.dateFormat = "M/d HH:mm"
        switch notice {
        case .updateReady(let remote, let item):
            return Alert(
                title: Text("金魚腦有新版（\(remote)）"),
                message: Text("已經先幫你備份好了（\(df.string(from: item.info.createdAt))，\(item.info.summary)）。可以去 Feather 更新；切過去時會再補備份一次最新的。"),
                primaryButton: .default(Text("打開 Feather")) { AutoBackup.openFeather() },
                secondaryButton: .cancel(Text("等一下")))
        case .backedUpForInstall(let item):
            guard let item else {
                return Alert(title: Text("備份失敗"),
                             message: Text("這次沒有備份成功，先不要更新。可以到設定 →「自動備份」再按一次「現在備份」。"),
                             dismissButton: .default(Text("好")))
            }
            return Alert(
                title: Text("備份好了，可以更新"),
                message: Text("\(df.string(from: item.info.createdAt))，\(item.info.summary)。"),
                primaryButton: .default(Text("打開 Feather")) { AutoBackup.openFeather() },
                secondaryButton: .cancel(Text("等一下")))
        case .dataDropped(let current, let item):
            return Alert(
                title: Text("資料好像變少了"),
                message: Text("現在只有 \(current) 筆，\(df.string(from: item.info.createdAt)) 的備份有 \(item.info.total) 筆（\(item.info.summary)）。要從備份補回缺少的嗎？只會補回，不會刪掉或覆蓋現在的資料。"),
                primaryButton: .default(Text("從備份補回")) {
                    let msg = autoBackup.restore(item, into: context)
                    autoBackup.dismissDrop(item)
                    // 等這個提醒收起來再顯示結果
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { backupRestoreMessage = msg }
                },
                secondaryButton: .cancel(Text("不用")) { autoBackup.dismissDrop(item) })
        }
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
        switch AppRouter.link(for: url) {
        case .home, .today:
            router.tab = AppRouter.today
        case .inbox:
            // AI（Muse／Claude）寫入後給的連結：關掉蓋在上面的畫面、回今日頁最上面，
            // 走跟手動打開一樣的同步（收件匣已處理過的不會重複套用；刪除等照舊要按確認）。
            openedNote = nil; openedTodo = nil; openedProject = nil
            router.tab = AppRouter.today
            router.inboxTick += 1
            Task { await MuseSync.shared.sync(context: context, force: true) }
        case .quick:
            router.tab = AppRouter.today
            router.quickTick += 1
        case .todos:
            router.tab = AppRouter.todos
        case .calendar(let day):
            // lazytodo://calendar/2026-12-15（小工具點日期）開到那天
            router.tab = AppRouter.calendar
            if let day { router.calendarDay = day }
        case .classroom(let camera):
            // lazytodo://class（控制中心、捷徑）、lazytodo://class/camera（動態島「拍簡報」）
            rec.open(camera: camera)
        case .backup:
            // 新版本通知：先把現在的資料備份好，再提示去 Feather 更新
            autoBackup.backupForInstall(context)
        case .note(let id):
            router.tab = AppRouter.notes
            openedNote = (try? context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })))?.first
        }
    }
}
