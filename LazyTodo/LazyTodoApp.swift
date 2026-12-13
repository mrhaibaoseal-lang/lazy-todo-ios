import SwiftUI
import SwiftData
import UIKit

// 整個 App 只有這一個 @main（小工具那邊用的是 WidgetBundle 的 @main，屬於另一個 target）。
@main
struct LazyTodoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // 一定要在第一次碰資料庫（Persistence.shared）之前：先把資料庫原檔複製出來救資料
        RescueCopy.run()
        DrawerDefaults.seedIfNeeded(Persistence.shared.mainContext)
        DrawerDefaults.migrateIcons(Persistence.shared.mainContext)
        TodoOps.seedListsIfNeeded(Persistence.shared.mainContext)
        PromptDefaults.seedIfNeeded(Persistence.shared.mainContext)
        NoteTrash.purgeExpired(in: Persistence.shared.mainContext)
        OrphanRecovery.runOnce(Persistence.shared.mainContext)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
        }
        .modelContainer(Persistence.shared)
        // AI 要看整篇筆記時，App 沒開也有機會在背景先傳；也順便查有沒有新版、有就先備份（iOS 決定時間，不保證）
        .backgroundTask(.appRefresh(MuseBackground.id)) {
            await AutoBackup.shared.backgroundRefresh()
            await MuseSync.shared.backgroundRefresh()
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // 一定要在啟動完成前設定，才收得到使用者按通知按鈕的結果。
        NotificationHandler.shared.setUp()
        return true
    }
}
