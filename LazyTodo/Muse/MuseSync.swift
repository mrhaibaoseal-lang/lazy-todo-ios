import Foundation
import Security
import SwiftData
import UIKit

/// App token 存在 Keychain（只在這支手機，不進備份、不進 repo）。
enum MuseKeychain {
    private static let service = "com.mrhai.lazytodo.muse"
    private static let account = "app-token"

    static func read() -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    @discardableResult
    static func save(_ token: String) -> Bool {
        delete()
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(q as CFDictionary)
    }
}

struct MuseMessage: Error { let text: String; init(_ t: String) { text = t } }

/// 和 Worker 溝通：回前景時拉收件匣 → 套用（要確認的先放著）→ ack → 上傳唯讀快照。
@MainActor
final class MuseSync: ObservableObject {
    static let shared = MuseSync()

    private enum Key {
        static let url = "lazytodo.muse.url"
        static let lastSync = "lazytodo.muse.lastSync"
        static let lastImported = "lazytodo.muse.lastImported"
        static let lastError = "lazytodo.muse.lastError"
        static let totalImported = "lazytodo.muse.totalImported"
        /// 已經套用、但 ack 還沒成功的 id（避免 ack 失敗時重複建立）
        static let applied = "lazytodo.muse.appliedPendingAck"
    }

    private let defaults = UserDefaults.standard
    @Published private(set) var syncing = false
    private var rerunRequested = false
    @Published private(set) var lastSync: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var lastImported: [String] = []
    /// 有新的 Muse 動作進來時 +1（今日頁卡片重讀）。
    @Published var activityTick = 0

    init() {
        lastSync = defaults.object(forKey: Key.lastSync) as? Date
        lastError = defaults.string(forKey: Key.lastError)
        lastImported = defaults.stringArray(forKey: Key.lastImported) ?? []
    }

    var baseURL: String { defaults.string(forKey: Key.url) ?? "" }
    var isConnected: Bool { !baseURL.isEmpty && MuseKeychain.read() != nil }
    var totalImported: Int { defaults.integer(forKey: Key.totalImported) }

    /// 把使用者貼的網址整理成 https://xxx.workers.dev（去掉結尾的 /、/setup、/mcp）。
    static func normalize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        if !s.lowercased().hasPrefix("http") { s = "https://" + s }
        guard var c = URLComponents(string: s), let host = c.host, host.contains(".") else { return nil }
        c.scheme = "https"
        c.path = ""
        c.query = nil
        c.fragment = nil
        return c.string
    }

    // MARK: - 連接

    /// 測試網址＋token，成功才存起來並馬上同步一次。回傳錯誤訊息（nil＝成功）。
    func connect(url raw: String, token rawToken: String, context: ModelContext) async -> String? {
        guard let base = Self.normalize(raw) else { return "網址看起來不對，要像 https://lazytodo-muse.xxx.workers.dev" }
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.hasPrefix("lta_") else {
            return token.hasPrefix("ltm_") ? "這是給 Muse 的 token，App 要貼 lta_ 開頭的那組" : "App token 要是 lta_ 開頭"
        }
        do {
            _ = try await request("GET", "/api/status", base: base, token: token)
        } catch {
            return describe(error)
        }
        defaults.set(base, forKey: Key.url)
        guard MuseKeychain.save(token) else { return "token 存不進 Keychain" }
        await sync(context: context, force: true)
        return nil
    }

    func disconnect() {
        MuseKeychain.delete()
        defaults.removeObject(forKey: Key.url)
        defaults.removeObject(forKey: Key.lastError)
        defaults.removeObject(forKey: Key.applied)
        DesktopSync.shared.setEnabled(false)
        defaults.removeObject(forKey: MuseConfirm.key)   // 中斷後不再執行 AI 留下的待確認修改
        lastError = nil
        activityTick += 1
    }

    // MARK: - 同步

    /// 回前景時呼叫；30 秒內同步過就跳過（避免切 App 來回一直打）。
    func sync(context: ModelContext, force: Bool = false) async {
        guard isConnected else { return }
        if syncing {
            // 正在同步時點了 lazytodo://inbox：這次做完再補拉一次，才收得到剛寫進來的
            if force { rerunRequested = true }
            return
        }
        if !force, let last = lastSync, Date().timeIntervalSince(last) < 30 { return }
        syncing = true
        defer {
            syncing = false
            if rerunRequested {
                rerunRequested = false
                Task { await sync(context: context, force: true) }
            }
        }
        do {
            let imported = try await pullInbox(context: context)
            // ack 之後才送電腦版的資料；另外跑，成敗和快慢都不影響這裡
            Task { await DesktopSync.shared.sync(context: context) }
            try await uploadSnapshot(context: context)
            // AI 要看的整篇筆記（lazytodo_read_note）：失敗不影響收件匣
            await MuseNoteShare.shared.process(context: context)
            let now = Date()
            lastSync = now
            defaults.set(now, forKey: Key.lastSync)
            if !imported.isEmpty {
                lastImported = imported
                defaults.set(imported, forKey: Key.lastImported)
                defaults.set(totalImported + imported.count, forKey: Key.totalImported)
            }
            lastError = nil
            defaults.removeObject(forKey: Key.lastError)
        } catch {
            lastError = describe(error)
            defaults.set(lastError, forKey: Key.lastError)
        }
    }

    private func pullInbox(context: ModelContext) async throws -> [String] {
        let data = try await request("GET", "/api/inbox")
        let items = try JSONDecoder().decode(MuseInboxResponse.self, from: data).items
        guard !items.isEmpty else { return [] }

        // 正在跑的電腦版上傳是套用前讀的資料，不能算「已經包含這批修改」
        DesktopSync.shared.inboxWillApply()
        var applied = Set(defaults.stringArray(forKey: Key.applied) ?? [])
        var names: [String] = []
        var records: [MuseRecord] = []
        var waiting: [MusePendingConfirm] = []
        var touched = Set<UUID>()
        var results: [String: MuseApply.Report] = [:]
        for item in items where !applied.contains(item.id) {
            if let why = MuseConfirm.reason(for: item, in: context, touched: touched) {
                // 刪除、一次改很多、整篇換內容、你改過的：先放今日頁等你按
                waiting.append(MuseConfirm.pending(item, reason: why, in: context))
                results[item.id] = MuseApply.Report(status: "awaitingConfirm", detail: "等使用者在 App 裡按確認（\(MuseConfirm.reasonText(why))）")
                applied.insert(item.id)
                continue
            }
            let (o, report) = MuseApply.applyReporting(item, in: context)
            if let o {
                let r = MuseActivity.record(o, source: item.source)
                records.append(r)
                names.append(r.line)
                if let t = o.targetID { touched.insert(t) }
            }
            results[item.id] = report
            applied.insert(item.id)
        }
        try? context.save()
        MuseActivity.append(records)
        MuseConfirm.add(waiting)
        if !records.isEmpty || !waiting.isEmpty { activityTick += 1 }
        defaults.set(Array(applied), forKey: Key.applied)
        if !names.isEmpty {
            WidgetSync.refresh(context)
            await ReviewScheduler.reschedule(context)
        }

        // 每一筆的結果（成功／找不到／重複…）也回報給 Worker，Muse 用 lazytodo_inbox_status 看得到
        let body = try JSONEncoder().encode(AckBody(ids: items.map(\.id), results: results))
        _ = try await request("POST", "/api/ack", body: body)
        // ack 成功：這批不用再記
        let acked = Set(items.map(\.id))
        defaults.set(Array(applied.subtracting(acked)), forKey: Key.applied)
        return names
    }

    private struct AckBody: Encodable {
        var ids: [String]
        var results: [String: MuseApply.Report]
    }

    /// App 切到背景時再上傳一次快照（使用者在 App 裡改的東西，Muse 不用等下次打開才看得到）。
    func uploadSnapshotOnLeave(context: ModelContext) {
        DesktopSync.shared.syncOnLeave(context: context)
        guard isConnected, !syncing else { return }
        Task { @MainActor in
            let bg = UIApplication.shared.beginBackgroundTask(withName: "muse.snapshot")
            defer { UIApplication.shared.endBackgroundTask(bg) }
            try? await self.uploadSnapshot(context: context)
            await MuseNoteShare.shared.process(context: context)
        }
        MuseBackground.schedule()
    }

    /// 背景刷新（iOS 決定什麼時候跑，不保證）：只看有沒有 AI 要看的筆記、順便更新快照。
    func backgroundRefresh() async {
        guard isConnected else { return }
        let context = Persistence.shared.mainContext
        try? await uploadSnapshot(context: context)
        await MuseNoteShare.shared.process(context: context)
        await DesktopSync.shared.backgroundRefresh(context: context)
        MuseBackground.schedule()
    }

    private func uploadSnapshot(context: ModelContext) async throws {
        let snap = MuseSnapshot.build(context)
        let data = try JSONEncoder().encode(snap)
        _ = try await request("PUT", "/api/snapshot", body: data)
    }

    nonisolated static func sourceName(_ source: String?) -> String {
        switch source {
        case "claude": return "Claude"
        case "desktop": return "電腦版"
        default: return "Muse"
        }
    }

    static func kindName(_ kind: String) -> String {
        switch kind {
        case "todo": return "待辦"
        case "note": return "筆記"
        case "checklist": return "清單"
        case "project": return "專案"
        case "expense": return "花費"
        case "template": return "範本"
        case "gear": return "器材"
        case "todolist": return "待辦清單"
        case "drawer": return "抽屜"
        case "action": return "修改"
        default: return kind
        }
    }

    // MARK: - Claude 專用 token

    /// 產生（或換一組新的）Claude 連接網址；舊的立刻失效。網址本身就是鑰匙，只顯示這一次。
    func makeClaudeURL() async -> Result<String, MuseMessage> {
        do {
            let data = try await request("POST", "/api/claude-token")
            struct R: Decodable { var mcpUrl: String }
            return .success(try JSONDecoder().decode(R.self, from: data).mcpUrl)
        } catch let e as HTTPError where e.status == 404 {
            return .failure(MuseMessage("Worker 還是舊版，先把這次的更新部署上去"))
        } catch {
            return .failure(MuseMessage(describe(error)))
        }
    }

    /// 停用 Claude（Muse 不受影響）。回傳錯誤訊息（nil＝成功）。
    func revokeClaude() async -> String? {
        do {
            _ = try await request("DELETE", "/api/claude-token")
            return nil
        } catch {
            return describe(error)
        }
    }

    /// Worker 上有沒有 Claude token（nil＝問不到）。
    func claudeConnected() async -> Bool? {
        guard let data = try? await request("GET", "/api/status") else { return nil }
        struct S: Decodable { var claudeConnected: Bool? }
        return (try? JSONDecoder().decode(S.self, from: data))?.claudeConnected
    }

    // MARK: - HTTP

    struct HTTPError: Error { let status: Int }

    func request(_ method: String, _ path: String, body: Data? = nil, base: String? = nil, token: String? = nil,
                 contentType: String = "application/json", timeout: TimeInterval = 20) async throws -> Data {
        guard let b = base ?? (baseURL.isEmpty ? nil : baseURL),
              let t = token ?? MuseKeychain.read(),
              let url = URL(string: b + path) else { throw HTTPError(status: 0) }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw HTTPError(status: status) }
        return data
    }

    private func describe(_ error: Error) -> String {
        if let h = error as? HTTPError {
            switch h.status {
            case 401: return "token 不對（要貼 setup 頁的 App token，lta_ 開頭）"
            case 404: return "網址不對，或 Worker 還沒部署好"
            case 413: return "資料太多，快照上傳失敗（收件匣照常）"
            case 0: return "網址不對"
            default: return "伺服器錯誤（\(h.status)）"
            }
        }
        if (error as? URLError) != nil { return "連不上（沒有網路或網址錯）" }
        return error.localizedDescription
    }
}
