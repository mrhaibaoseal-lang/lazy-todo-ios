import Foundation
import SwiftData

/// AI（Muse／Claude）送來、但不直接套用的修改：要你在今日頁按「執行」才做。
/// 原因：
/// - delete：刪除（不管 Worker 版本，三種刪除一律先問）
/// - batch：一次改超過 3 個
/// - rewrite：整篇換掉筆記內容
/// - conflict：AI 讀快照之後，你在手機上又改過這件
struct MusePendingConfirm: Codable, Identifiable, Equatable {
    var item: MuseInboxItem
    var reason: String
    /// 對象收到時的名稱（顯示用）
    var name: String
    var receivedAt: Date
    var id: String { item.id }

    var reasonText: String { MuseConfirm.reasonText(reason) }
    var sourceName: String { MuseSync.sourceName(item.source) }
}

@MainActor
enum MuseConfirm {
    static let key = "lazytodo.muse.awaitingConfirm"
    static let maxKept = 100
    static let deleteActions: Set<String> = ["todo_delete", "note_delete", "milestone_delete", "expense_delete"]

    nonisolated static func reasonText(_ reason: String) -> String {
        switch reason {
        case "delete": return "刪除"
        case "batch": return "一次改很多"
        case "rewrite": return "整篇換掉內容"
        case "conflict": return "你在手機上改過"
        default: return "要確認"
        }
    }

    // MARK: - 存取

    static func load(_ defaults: UserDefaults = .standard) -> [MusePendingConfirm] {
        guard let d = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([MusePendingConfirm].self, from: d)) ?? []
    }

    static func save(_ list: [MusePendingConfirm], _ defaults: UserDefaults = .standard) {
        if list.isEmpty { defaults.removeObject(forKey: key); return }
        if let d = try? JSONEncoder().encode(Array(list.suffix(maxKept))) { defaults.set(d, forKey: key) }
    }

    static func add(_ new: [MusePendingConfirm], _ defaults: UserDefaults = .standard) {
        var list = load(defaults)
        var have = Set(list.map(\.id))
        for p in new where !have.contains(p.id) {
            list.append(p)
            have.insert(p.id)
        }
        save(list, defaults)
    }

    static func remove(_ ids: Set<String>, _ defaults: UserDefaults = .standard) {
        save(load(defaults).filter { !ids.contains($0.id) }, defaults)
    }

    // MARK: - 要不要先問

    /// nil＝可以直接套用。touched＝同一批前面已經改過的對象（它們本來就會和快照不一樣，不算衝突）。
    static func reason(for item: MuseInboxItem, in context: ModelContext, touched: Set<UUID> = []) -> String? {
        guard item.kind == "action", let action = item.action else { return nil }
        if let tid = item.targetId.flatMap(UUID.init(uuidString:)), !touched.contains(tid),
           conflicts(item, target: tid, in: context) {
            return "conflict"
        }
        if deleteActions.contains(action) { return "delete" }
        if let c = item.confirm, !c.isEmpty { return c }
        return nil
    }

    /// expect 裡的每個值，和對象現在的值比；對象找不到就不算衝突（套用時會略過）。
    static func conflicts(_ item: MuseInboxItem, target tid: UUID, in context: ModelContext) -> Bool {
        guard let expect = item.expect, !expect.isEmpty, let now = current(item, target: tid, in: context) else { return false }
        return expect.contains { k, v in now[k].map { $0 != v } ?? false }
    }

    /// 對象現在的值，格式和 MuseSnapshot 一樣（Worker 的 expect 就是從快照抄的）。
    static func current(_ item: MuseInboxItem, target tid: UUID, in context: ModelContext) -> [String: String]? {
        let action = item.action ?? ""
        if action.hasPrefix("todo_") {
            guard let t = MuseStore.todo(tid, context), !t.isGone else { return nil }
            return ["title": t.title, "due": t.dueDate.map { MuseDate.format($0, hasTime: t.hasTime) } ?? ""]
        }
        if action.hasPrefix("note_") {
            guard let n = MuseStore.note(tid, context), !n.isGone else { return nil }
            return ["updated": MuseDate.format(n.updatedAt, hasTime: true)]
        }
        if action.hasPrefix("project_") {
            guard let p = MuseStore.project(tid, context) else { return nil }
            return ["name": p.name,
                    "start": p.startDate.map { MuseDate.format($0, hasTime: false) } ?? "",
                    "deadline": p.deadline.map { MuseDate.format($0, hasTime: false) } ?? ""]
        }
        if action.hasPrefix("milestone_") {
            guard let m = MuseStore.milestone(tid, context), !m.isGone else { return nil }
            return ["title": m.title, "date": MuseDate.format(m.date, hasTime: m.hasTime)]
        }
        if action.hasPrefix("expense_") {
            guard let e = MuseStore.expense(tid, context) else { return nil }
            return ["title": e.title, "amount": String(e.amount)]
        }
        if action.hasPrefix("gear_") {
            guard let g = MuseStore.gear(tid, context) else { return nil }
            return ["name": g.name]
        }
        return nil
    }

    /// 卡片上顯示的對象名稱。
    static func name(for item: MuseInboxItem, in context: ModelContext) -> String {
        guard let tid = item.targetId.flatMap(UUID.init(uuidString:)) else { return item.label ?? "" }
        let action = item.action ?? ""
        if action.hasPrefix("todo_"), let t = MuseStore.todo(tid, context) { return t.title }
        if action.hasPrefix("note_"), let n = MuseStore.note(tid, context) { return n.headline }
        if action.hasPrefix("project_"), let p = MuseStore.project(tid, context) { return p.name }
        if action.hasPrefix("milestone_"), let m = MuseStore.milestone(tid, context) { return m.title }
        if action.hasPrefix("expense_"), let e = MuseStore.expense(tid, context) { return "\(e.title) $\(e.amount)" }
        if action.hasPrefix("gear_"), let g = MuseStore.gear(tid, context) { return g.name }
        return item.label ?? ""
    }

    static func pending(_ item: MuseInboxItem, reason: String, in context: ModelContext) -> MusePendingConfirm {
        MusePendingConfirm(item: item, reason: reason, name: name(for: item, in: context), receivedAt: Date())
    }

    // MARK: - 使用者按了

    /// 執行。回傳 false＝對象已經不在了（還是會從待確認拿掉）。
    @discardableResult
    static func approve(_ p: MusePendingConfirm, in context: ModelContext) async -> Bool {
        remove([p.id])
        guard let o = MuseApply.perform(p.item, in: context) else { return false }
        MuseActivity.append([MuseActivity.record(o, source: p.item.source)])
        try? context.save()
        WidgetSync.refresh(context)
        await ReviewScheduler.reschedule(context)
        return true
    }

    static func reject(_ p: MusePendingConfirm) {
        remove([p.id])
    }
}

extension Note {
    /// 有圖片、PDF、分鏡、錄音、引用、格式等 Markdown 表達不出來的東西：AI 不能整篇換掉內容。
    var museRich: Bool {
        if kindRaw == "photo" || kindRaw == "pdf" || isScript || !photoFileNames.isEmpty { return true }
        let plain: Set<BlockType> = [.h1, .h2, .text, .todo, .bullet, .callout, .table, .divider]
        return blocksOrLegacy.contains { b in
            !plain.contains(b.type) || b.photo != nil || !b.children.isEmpty || b.refID != nil || b.plan != nil
                || b.frames != nil || b.projectID != nil || b.price != nil || b.bold == true || b.colorKey != nil
                || b.highlight == true || !b.body.isEmpty
        }
    }

    /// 比快照給 AI 看的摘錄長：AI 沒看到全文。
    var museTruncated: Bool { bodyText.count > MuseSnapshot.excerptLength }
}
