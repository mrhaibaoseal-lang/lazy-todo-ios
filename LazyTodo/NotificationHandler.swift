import Foundation
import UserNotifications
import SwiftData

/// 負責：註冊通知分類（兩個按鈕）、排 10 秒後的提醒、接收使用者按了哪個按鈕。
final class NotificationHandler: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationHandler()

    static let categoryID = "TODO_REMINDER"
    static let doneActionID = "DONE"
    static let snoozeActionID = "SNOOZE"
    static let draftCategoryID = "DRAFT_REVIEW"
    static let reviewNoteCategoryID = "REVIEW_NOTE"
    static let keepActionID = "KEEP"
    static let archiveActionID = "ARCHIVE"

    /// 收到按鈕結果後發給畫面的通知，讓畫面重新讀資料。
    static let didReceiveAction = Notification.Name("LazyTodoDidReceiveAction")
    /// 點了通知本身：打開那件待辦／那則筆記／那個專案。
    static let openItem = Notification.Name("LazyTodoOpenItem")

    func setUp() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let done = UNNotificationAction(identifier: Self.doneActionID, title: "✅ 做完了", options: [])
        let snooze = UNNotificationAction(identifier: Self.snoozeActionID, title: "⏰ 明天再說", options: [])
        let category = UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [done, snooze],
            intentIdentifiers: [],
            options: []
        )
        let keep = UNNotificationAction(identifier: Self.keepActionID, title: "還要", options: [])
        let archive = UNNotificationAction(identifier: Self.archiveActionID, title: "收起來", options: [])
        let draft = UNNotificationCategory(identifier: Self.draftCategoryID, actions: [keep, archive],
                                           intentIdentifiers: [], options: [])
        let review = UNNotificationCategory(identifier: Self.reviewNoteCategoryID, actions: [],
                                            intentIdentifiers: [], options: [])
        center.setNotificationCategories([category, draft, review])
    }

    /// 先請求權限，再排一個 10 秒後的本機通知。回傳給畫面顯示的結果文字。
    func scheduleTestReminder() async -> String {
        let center = UNUserNotificationCenter.current()
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            guard granted else {
                return "❌ 沒有通知權限，請到「設定 > 通知 > 懶人待辦」打開"
            }

            let content = UNMutableNotificationContent()
            content.title = "懶人待辦 測試提醒"
            content.body = "長按這則通知，試試下面的兩個按鈕"
            content.sound = .default
            content.categoryIdentifier = Self.categoryID

            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 10, repeats: false)
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: trigger)
            try await center.add(request)
            return "✅ 已排好，10 秒後會跳通知（可以先回桌面等）"
        } catch {
            return "❌ 排通知失敗：\(error.localizedDescription)"
        }
    }

    // App 開著的時候通知也照樣跳出來。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    // 使用者按了通知上的按鈕（或點了通知本身）。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let name: String
        switch response.actionIdentifier {
        case Self.doneActionID:
            name = "做完了"
        case Self.snoozeActionID:
            name = "明天再說"
        case Self.keepActionID:
            name = "草稿還要"
        case Self.archiveActionID:
            name = "草稿收起來"
        case UNNotificationDefaultActionIdentifier:
            name = "點了通知本身（沒有按按鈕）"
        case UNNotificationDismissActionIdentifier:
            name = "把通知滑掉"
        default:
            name = "其他（\(response.actionIdentifier)）"
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hant_TW")
        formatter.dateFormat = "M/d HH:mm:ss"
        SharedStore.saveLastAction("\(name)（\(formatter.string(from: Date()))）")

        let info = response.notification.request.content.userInfo
        let actionID = response.actionIdentifier
        await MainActor.run { Self.apply(action: actionID, info: info) }

        let ids = info.reduce(into: [String: String]()) { r, kv in
            if let k = kv.key as? String, let v = kv.value as? String { r[k] = v }
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.didReceiveAction, object: nil)
            if actionID == UNNotificationDefaultActionIdentifier {
                NotificationCenter.default.post(name: Self.openItem, object: nil, userInfo: ids)
            }
        }
    }

    /// 通知上的按鈕真的改資料：做完了、明天再說、草稿還要／收起來。
    @MainActor
    static func apply(action: String, info: [AnyHashable: Any]) {
        // 用畫面同一個資料庫連線，改完畫面馬上看得到（另開連線時，App 開著也不會更新）
        let ctx = Persistence.shared.mainContext
        let cal = Calendar.current

        if let s = info["todoID"] as? String, let id = UUID(uuidString: s),
           let todo = (try? ctx.fetch(FetchDescriptor<TodoItem>(predicate: #Predicate { $0.id == id })))?.first {
            if action == doneActionID {
                TodoOps.setDone(todo, true, in: ctx)
            } else if action == snoozeActionID {
                let tomorrow = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: Date())) ?? Date()
                if todo.hasTime, let d = todo.dueDate {
                    let c = cal.dateComponents([.hour, .minute], from: d)
                    todo.dueDate = cal.date(bySettingHour: c.hour ?? 9, minute: c.minute ?? 0, second: 0, of: tomorrow)
                } else {
                    todo.dueDate = tomorrow
                }
            }
        }

        if let s = info["milestoneID"] as? String, let id = UUID(uuidString: s),
           let m = (try? ctx.fetch(FetchDescriptor<Milestone>(predicate: #Predicate { $0.id == id })))?.first {
            if action == doneActionID {
                m.done = true
                m.doneAt = Date()
            } else if action == snoozeActionID {
                m.date = cal.date(byAdding: .day, value: 1, to: m.date) ?? m.date
            }
        }

        if let s = info["noteID"] as? String, let id = UUID(uuidString: s),
           let note = (try? ctx.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })))?.first {
            if action == keepActionID {
                note.updatedAt = Date()
            } else if action == archiveActionID {
                note.archived = true
            }
        }

        try? ctx.save()
        WidgetSync.refresh(ctx)
        Task { await ReviewScheduler.reschedule(ctx) }
    }
}
