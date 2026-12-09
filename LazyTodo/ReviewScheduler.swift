import Foundation
import SwiftData
import UserNotifications

/// 回顧機制：東西會自己回來找你。
/// A：有日期的待辦，提前 3 天、1 天提醒，當天再提醒。
/// D：拍片抽屜裡有日期的筆記，前一天晚上推器材單（未勾選的勾選項目）。
/// F：草稿抽屜裡的筆記 3 天沒動，問「還要嗎？」。
/// （E 是首頁每日隨機翻一則，不推通知。）
enum ReviewScheduler {
    static let prefix = "review."
    static let fNotifiedKey = "lazytodo.fNotified"

    private static var cal: Calendar { Calendar.current }

    private static func request(id: String, title: String, body: String, fire: Date,
                                category: String, userInfo: [String: String]) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = category
        content.userInfo = userInfo
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }

    private static func at(_ hour: Int, on day: Date) -> Date {
        cal.date(bySettingHour: hour, minute: 0, second: 0, of: cal.startOfDay(for: day)) ?? day
    }

    @MainActor
    static func reschedule(_ context: ModelContext) async {
        let now = Date()
        var wanted: [String: (Date, UNNotificationRequest)] = [:]
        var keep = Set<String>()
        var notified = Set(UserDefaults.standard.stringArray(forKey: fNotifiedKey) ?? [])

        // A：待辦
        let todos = (try? context.fetch(FetchDescriptor<TodoItem>())) ?? []
        for t in todos where !t.isDone {
            guard let due = t.dueDate else { continue }
            let info = ["todoID": t.id.uuidString]
            if t.remindOffsets.isEmpty {
                for offset in [3, 1] {
                    guard let day = cal.date(byAdding: .day, value: -offset, to: cal.startOfDay(for: due)) else { continue }
                    let fire = at(9, on: day)
                    guard fire > now else { continue }
                    let id = "\(prefix)A.\(t.id).\(offset)"
                    wanted[id] = (fire, request(id: id, title: "快到了：\(t.title)",
                                                body: "\(DateText.mdE(due)) 到期（還有 \(offset) 天）",
                                                fire: fire, category: "TODO_REMINDER", userInfo: info))
                }
                let fire = t.hasTime ? due : at(9, on: due)
                if fire > now {
                    let id = "\(prefix)T.\(t.id)"
                    wanted[id] = (fire, request(id: id, title: t.title, body: "今天要做",
                                                fire: fire, category: "TODO_REMINDER", userInfo: info))
                }
            } else {
                let base = t.hasTime ? due : at(9, on: due)
                for off in t.remindOffsets {
                    guard let fire = cal.date(byAdding: .minute, value: off, to: base), fire > now else { continue }
                    let id = "\(prefix)T.\(t.id).o\(off)"
                    wanted[id] = (fire, request(id: id, title: off == 0 ? t.title : "快到了：\(t.title)",
                                                body: off == 0 ? "今天要做" : "\(DateText.mdE(due)) 到期",
                                                fire: fire, category: "TODO_REMINDER", userInfo: info))
                }
            }
        }

        // 專案：里程碑（前一晚 21:00、當天 9:00）與期限（前 N 天 9:00）
        let projects = (try? context.fetch(FetchDescriptor<Project>())) ?? []
        for p in projects where !p.finished {
            for m in p.milestones where !m.done {
                let info = ["milestoneID": m.id.uuidString]
                if m.remindEve, let day = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: m.date)) {
                    let fire = at(21, on: day)
                    if fire > now {
                        let id = "\(prefix)M.\(m.id).eve"
                        wanted[id] = (fire, request(id: id, title: "明天：\(m.title)", body: "專案「\(p.name)」\(m.tentative ? "（暫訂）" : "")",
                                                    fire: fire, category: "TODO_REMINDER", userInfo: info))
                    }
                }
                if m.remindDay {
                    let fire = m.hasTime ? m.date : at(9, on: m.date)
                    if fire > now {
                        let id = "\(prefix)M.\(m.id).day"
                        wanted[id] = (fire, request(id: id, title: "今天：\(m.title)", body: "專案「\(p.name)」",
                                                    fire: fire, category: "TODO_REMINDER", userInfo: info))
                    }
                }
            }
            if let dl = p.deadline {
                for d in p.remindDays {
                    guard let day = cal.date(byAdding: .day, value: -d, to: cal.startOfDay(for: dl)) else { continue }
                    let fire = at(9, on: day)
                    guard fire > now else { continue }
                    let id = "\(prefix)P.\(p.id).\(d)"
                    wanted[id] = (fire, request(id: id, title: "\(p.name) 的\(p.deadlineLabel)快到了",
                                                body: "還有 \(d) 天（\(DateText.mdE(dl))）",
                                                fire: fire, category: "REVIEW_NOTE", userInfo: [:]))
                }
            }
        }

        // D、F：筆記
        let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        for n in notes where !n.archived {
            let drawerName = n.drawer?.name ?? ""

            if drawerName == "拍片", let due = n.dueDate,
               let day = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: due)) {
                let fire = at(18, on: day)
                if fire > now {
                    let gear = n.blocks.filter { $0.type == .todo && !$0.checked && !$0.text.isEmpty }.prefix(5).map { $0.text }
                    let body = gear.isEmpty ? "別忘了檢查器材和鏡頭靈感" : "器材：" + gear.joined(separator: "、")
                    let id = "\(prefix)D.\(n.id)"
                    wanted[id] = (fire, request(id: id, title: "明天要拍：\(n.headline)", body: body,
                                                fire: fire, category: "REVIEW_NOTE", userInfo: ["noteID": n.id.uuidString]))
                }
            }

            if drawerName == "草稿" {
                let key = "\(prefix)F.\(n.id).\(Int(n.updatedAt.timeIntervalSince1970))"
                keep.insert(key)
                if notified.contains(key) { continue }
                var day = cal.date(byAdding: .day, value: 3, to: n.updatedAt) ?? now
                var fire = at(10, on: day)
                if fire <= now {
                    day = cal.date(byAdding: .day, value: 1, to: now) ?? now
                    fire = at(10, on: day)
                }
                wanted[key] = (fire, request(id: key, title: "草稿放 3 天了",
                                             body: "「\(n.headline)」還要留著嗎？",
                                             fire: fire, category: "DRAFT_REVIEW", userInfo: ["noteID": n.id.uuidString]))
                notified.insert(key)
            }
        }
        UserDefaults.standard.set(Array(notified), forKey: fNotifiedKey)

        guard !wanted.isEmpty || !keep.isEmpty else {
            await removeStale(keeping: [])
            return
        }

        let center = UNUserNotificationCenter.current()
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            status = await center.notificationSettings().authorizationStatus
        }
        guard status == .authorized || status == .provisional else { return }

        // iOS 最多同時排 64 個，取最近的 50 個
        let chosen = wanted.sorted { $0.value.0 < $1.value.0 }.prefix(50)
        let chosenIDs = Set(chosen.map { $0.key })
        let pending = await center.pendingNotificationRequests().map { $0.identifier }
        await removeStale(keeping: chosenIDs.union(keep))
        for (id, item) in chosen where !pending.contains(id) {
            try? await center.add(item.1)
        }
    }

    private static func removeStale(keeping: Set<String>) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map { $0.identifier }
        let stale = pending.filter { $0.hasPrefix(prefix) && !keeping.contains($0) }
        if !stale.isEmpty { center.removePendingNotificationRequests(withIdentifiers: stale) }
    }
}
