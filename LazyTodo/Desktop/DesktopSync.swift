import Foundation
import SwiftData
import UIKit

/// 電腦版同步（第一階段）：手機的資料是正本，只上傳到自己的 Worker，不會從雲端改手機的資料庫。
/// 格式與流程見 docs/desktop-sync.md。
///
/// 送過什麼記在 Application Support 的檔案（不在 App Group、不動 SwiftData 模型）。
/// 手機突然少很多筆時不會跟著刪雲端，要使用者按了才刪（2026-12-13 資料被別的 App 洗掉過）。
@MainActor
final class DesktopSync: ObservableObject {
    static let shared = DesktopSync(
        stateURL: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("DesktopSync/state.json"),
        defaults: .standard,
        client: {
            let base = MuseSync.shared.baseURL
            guard !base.isEmpty, let token = MuseKeychain.read() else { return nil }
            return DesktopClient(base: base, token: token)
        },
        databaseWarning: { Persistence.warning },
        filesBase: { SharedStore.containerURL })

    private enum Key {
        static let enabled = "lazytodo.desktop.enabled"
        static let lastSync = "lazytodo.desktop.lastSync"
        static let cellularFiles = "lazytodo.desktop.cellularFiles"
    }

    /// 上次送到雲端的東西。
    struct State: Codable {
        var base: String
        var sent: [String: String]
        var unverified: Bool
        /// 雲端已經有的檔案；nil＝還沒問過
        var files: Set<String>?
    }

    struct Message: Error { let text: String; init(_ t: String) { text = t } }

    private let stateURL: URL?
    private let defaults: UserDefaults
    private let client: @MainActor () -> DesktopClient?
    private let databaseWarning: @MainActor () -> String?
    private let filesBase: @MainActor () -> URL?

    @Published private(set) var enabled: Bool
    @Published private(set) var lastSync: Date?
    @Published private(set) var lastError: String?
    /// 檔案那邊的說明（等 Wi-Fi、雲端滿了、太大傳不了）
    @Published private(set) var fileNote: String?
    @Published private(set) var progress: String?
    @Published private(set) var restoring = false
    /// 手機少了、還沒跟著刪雲端的（等使用者決定）
    @Published private(set) var blockedDeletes: [String] = []
    @Published private var hiddenDeletes: [String] = []
    /// 用行動網路也傳照片和 PDF（預設只用 Wi-Fi；文字資料不受影響）
    @Published var cellularFiles: Bool {
        didSet { defaults.set(cellularFiles, forKey: Key.cellularFiles) }
    }

    private var task: Task<Void, Never>?
    private var rerun = false
    private var confirmed = Set<String>()
    private var inboxGeneration = 0
    private var leaveTask = UIBackgroundTaskIdentifier.invalid

    init(stateURL: URL?, defaults: UserDefaults, client: @escaping @MainActor () -> DesktopClient?,
         databaseWarning: @escaping @MainActor () -> String?, filesBase: @escaping @MainActor () -> URL?) {
        self.stateURL = stateURL
        self.defaults = defaults
        self.client = client
        self.databaseWarning = databaseWarning
        self.filesBase = filesBase
        enabled = defaults.bool(forKey: Key.enabled)
        lastSync = defaults.object(forKey: Key.lastSync) as? Date
        cellularFiles = defaults.bool(forKey: Key.cellularFiles)
    }

    var running: Bool { task != nil }

    // MARK: - 開關

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        defaults.set(on, forKey: Key.enabled)
        // 重新打開時以雲端現有的清單為準，不相信關掉之前的紀錄
        if let stateURL { try? FileManager.default.removeItem(at: stateURL) }
        blockedDeletes = []
        hiddenDeletes = []
        lastError = nil
        fileNote = nil
        if !on {
            confirmed = []
            task?.cancel()
        }
    }

    // MARK: - 什麼時候跑

    /// 收件匣的修改要套用之前呼叫：這之前讀的資料不含那些修改，
    /// 不能跟電腦報到「已經同步完」，不然電腦會把還沒看到結果的修改拿掉。
    func inboxWillApply() { inboxGeneration += 1 }

    /// 同時只跑一個；正在跑就請它做完再跑一次。
    func sync(context: ModelContext) async {
        guard enabled, !restoring else { return }
        if let task {
            rerun = true
            await task.value
            // 等到的那次是被取消的（剛切回前景、剛重新打開開關）才要自己再跑
            guard task.isCancelled, self.task == nil, enabled, !restoring, !Task.isCancelled else { return }
        }
        let t = Task { await self.loop(context) }
        task = t
        await t.value
    }

    /// App 切到背景：跟系統要一點時間把最後的修改送上去，時間到就停（下次接著送）。
    func syncOnLeave(context: ModelContext) {
        guard enabled, !restoring else { return }
        endLeaveTask()
        leaveTask = UIApplication.shared.beginBackgroundTask(withName: "desktop.sync") {
            MainActor.assumeIsolated {
                DesktopSync.shared.task?.cancel()
                DesktopSync.shared.endLeaveTask()
            }
        }
        Task {
            await sync(context: context)
            endLeaveTask()
        }
    }

    private func endLeaveTask() {
        guard leaveTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(leaveTask)
        leaveTask = .invalid
    }

    func backgroundRefresh(context: ModelContext) async {
        await withTaskCancellationHandler {
            await sync(context: context)
        } onCancel: {
            Task { @MainActor in self.task?.cancel() }
        }
    }

    // MARK: - 少了很多筆

    var showDeleteCard: Bool { enabled && !blockedDeletes.isEmpty && blockedDeletes != hiddenDeletes }

    /// 「先不要」：今日頁收起來，數量變了才再問；設定頁一直看得到。
    func hideDeleteCard() { hiddenDeletes = blockedDeletes }

    /// 「連雲端一起刪」：只刪畫面上問的那幾筆。
    func confirmDeletes(context: ModelContext) async {
        confirmed = Set(blockedDeletes)
        await sync(context: context)
    }

    // MARK: - 上傳

    private func loop(_ context: ModelContext) async {
        defer {
            progress = nil
            task = nil
        }
        repeat {
            rerun = false
            do {
                try await once(context)
                lastError = nil
            } catch {
                if !Task.isCancelled { lastError = Self.describe(error) }
                return
            }
        } while rerun && !Task.isCancelled
    }

    private func once(_ context: ModelContext) async throws {
        guard databaseWarning() == nil else {
            throw Message("手機的資料庫沒有正常打開，先停止上傳。雲端的資料不會動。")
        }
        guard let client = client() else { throw Message("還沒連接（設定 → Muse AI 連接）") }
        progress = "檢查中…"

        var state = try await loadState(client)
        let generation = inboxGeneration
        try Self.checkReadable(context)
        let backup = Backup.snapshot(context)
        // 編碼、算 hash 放背景，不卡畫面
        let built = try await Task.detached(priority: .utility) { try DesktopRecords.build(backup) }.value
        let plan = DesktopRecords.plan(built.records, sent: state.sent, unverified: state.unverified, confirmed: confirmed)

        var sentCount = 0
        for batch in DesktopRecords.batches(plan.upload) {
            try Task.checkCancellation()
            progress = "上傳中 \(sentCount)／\(plan.upload.count)"
            do {
                try await client.push(records: batch)
            } catch let e as MuseSync.HTTPError where e.status == 413 && batch.count == 1 {
                // 單獨一筆大到雲端不收：跳過它，不要讓其他的都送不出去
                lastSkipped.insert(batch[0].key)
                continue
            }
            // 伺服器說好了才記
            for r in batch { state.sent[r.key] = r.hash; lastSkipped.remove(r.key) }
            save(state)
            sentCount += batch.count
        }
        for start in stride(from: 0, to: plan.deletes.count, by: 1000) {
            try Task.checkCancellation()
            let part = Array(plan.deletes[start..<min(start + 1000, plan.deletes.count)])
            try await client.push(deletes: part.compactMap { DesktopRecords.Key($0) }, confirmedDeletes: plan.confirmed)
            for k in part { state.sent[k] = nil }
            save(state)
        }
        confirmed.subtract(plan.deletes)
        blockedDeletes = plan.blocked
        if plan.blocked.isEmpty, state.unverified {
            state.unverified = false
            save(state)
        }

        // 上傳途中收件匣又套用了新修改：這輪不報到，馬上再跑一次
        guard generation == inboxGeneration else {
            rerun = true
            return
        }
        try await client.push(done: true)
        lastSync = Date()
        defaults.set(lastSync, forKey: Key.lastSync)

        try await uploadFiles(built.fileNames, client: client, state: &state)
    }

    /// 太大、雲端不收的紀錄（設定頁說明用）
    @Published private(set) var lastSkipped = Set<String>()

    private func uploadFiles(_ names: Set<String>, client: DesktopClient, state: inout State) async throws {
        guard let base = filesBase() else { return }
        let local = await Task.detached(priority: .utility) { DesktopRecords.localFiles(in: base, names: names) }.value
        var cloud: Set<String>
        if let known = state.files { cloud = known } else { cloud = Set(try await client.files()) }
        defer {
            state.files = cloud
            save(state)
        }
        let missing = local.filter { !cloud.contains($0) }
        fileNote = nil
        var tooBig = 0
        for (i, path) in missing.enumerated() {
            // 有新的修改等著送：先回去送，檔案晚點接著傳
            if rerun { return }
            try Task.checkCancellation()
            progress = "照片和 PDF \(i + 1)／\(missing.count)"
            do {
                try await client.upload(path, from: base.appendingPathComponent(path), cellular: cellularFiles)
                cloud.insert(path)
                if i % 20 == 19 {
                    state.files = cloud
                    save(state)
                }
            } catch let e as MuseSync.HTTPError where e.status == 507 {
                fileNote = "雲端空間滿了，還有 \(missing.count - i) 個檔案沒上傳。文字內容照常同步。"
                return
            } catch let e as MuseSync.HTTPError where e.status == 413 || e.status == 400 {
                tooBig += 1
            } catch let e as URLError where !cellularFiles && e.networkUnavailableReason == .expensive {
                fileNote = "還有 \(missing.count - i) 個照片或 PDF，等連上 Wi-Fi 再傳。"
                return
            } catch {
                // 剛好被使用者刪掉的檔案就跳過
                guard FileManager.default.fileExists(atPath: base.appendingPathComponent(path).path) else { continue }
                throw error
            }
        }
        if tooBig > 0 { fileNote = "有 \(tooBig) 個檔案雲端不收（單檔最多 90 MB），只留在手機。" }
    }

    /// 讀不到資料庫時 `Backup.snapshot` 會當成空的，那樣會誤以為全部被刪掉，所以先確認每一種都讀得到。
    private static func checkReadable(_ c: ModelContext) throws {
        do {
            _ = try c.fetch(FetchDescriptor<Drawer>())
            _ = try c.fetch(FetchDescriptor<TodoList>())
            _ = try c.fetch(FetchDescriptor<Note>())
            _ = try c.fetch(FetchDescriptor<TodoItem>())
            _ = try c.fetch(FetchDescriptor<Project>())
            _ = try c.fetch(FetchDescriptor<Expense>())
            _ = try c.fetch(FetchDescriptor<GearItem>())
            _ = try c.fetch(FetchDescriptor<GearKit>())
            _ = try c.fetch(FetchDescriptor<PromptTemplate>())
            _ = try c.fetch(FetchDescriptor<UserTemplate>())
        } catch {
            throw Message("手機的資料讀不到，先停止上傳。雲端的資料不會動。")
        }
    }

    // MARK: - 送過什麼

    private func loadState(_ client: DesktopClient) async throws -> State {
        if let stateURL, let d = try? Data(contentsOf: stateURL),
           let s = try? JSONDecoder().decode(State.self, from: d), s.base == client.base {
            return s
        }
        // 第一次、重裝、換了 Worker：先看雲端有什麼
        let sent = try await client.manifest()
        return State(base: client.base, sent: sent, unverified: !sent.isEmpty, files: nil)
    }

    private func save(_ s: State) {
        // 上傳途中被關掉：不要把剛清掉的紀錄又寫回去
        guard enabled, var url = stateURL, let d = try? JSONEncoder().encode(s) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: url, options: .atomic)
        // 不進 iPhone 備份：還原到舊資料時，要重新跟雲端比對
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? url.setResourceValues(v)
    }

    // MARK: - 從雲端補回

    /// 只補手機缺的，不覆蓋、不刪除（和從備份還原同一條路）。回傳給使用者看的結果。
    func restoreFromCloud(context: ModelContext) async -> String {
        guard databaseWarning() == nil else { return "手機的資料庫沒有正常打開，先不要補回。" }
        guard !restoring else { return "正在補回…" }
        guard let client = client() else { return "還沒連接（設定 → Muse AI 連接）" }
        restoring = true
        if let task {
            task.cancel()
            await task.value
        }
        defer {
            restoring = false
            progress = nil
        }
        do {
            progress = "下載中…"
            let rows = try await client.pullAll { self.progress = "下載中 \($0) 筆" }
            guard !rows.isEmpty else { return "雲端還沒有資料" }
            let (backup, unreadable) = await Task.detached(priority: .userInitiated) { DesktopRecords.assemble(rows) }.value
            var message = Backup.apply(backup, filesFrom: nil, into: context)
            WidgetSync.refresh(context)
            await ReviewScheduler.reschedule(context)
            // 同名的抽屜和清單會併進手機現有的，雲端那一份就是多的，下次同步直接拿掉，不用再問
            confirmed.formUnion(backup.drawers.map { "drawer/\($0.id.uuidString)" } + backup.lists.map { "list/\($0.id.uuidString)" })
            if unreadable > 0 { message += "。有 \(unreadable) 筆看不懂，沒有補回" }

            guard let base = filesBase() else { return message }
            let names = try await Task.detached(priority: .utility) { try DesktopRecords.build(backup).fileNames }.value
            let fm = FileManager.default
            let missing = try await client.files().filter { path in
                DesktopRecords.isSafe(path: path) && names.contains((path as NSString).lastPathComponent)
                    && !fm.fileExists(atPath: base.appendingPathComponent(path).path)
            }
            var ok = 0
            for (i, path) in missing.enumerated() {
                progress = "照片和 PDF \(i + 1)／\(missing.count)"
                if (try? await client.download(path, to: base.appendingPathComponent(path))) != nil { ok += 1 }
            }
            if ok > 0 { message += "。照片和 PDF 補回 \(ok) 個" }
            if ok < missing.count { message += "。還有 \(missing.count - ok) 個檔案沒下載到，可以再按一次" }
            return message
        } catch {
            return "補回沒有完成：\(Self.describe(error))"
        }
    }

    // MARK: - 設定頁用的

    func makePairCode() async -> Result<String, Message> {
        guard let client = client() else { return .failure(Message("還沒連接")) }
        do { return .success(try await client.pairCode()) } catch { return .failure(Message(Self.describe(error))) }
    }

    func devices() async -> [DesktopClient.Device]? { try? await client()?.devices() }
    func cloudStatus() async -> DesktopClient.Status? { try? await client()?.status() }

    /// 回傳錯誤訊息（nil＝成功）。
    func revoke(_ id: String) async -> String? {
        guard let client = client() else { return "還沒連接" }
        do {
            try await client.revoke(id)
            return nil
        } catch {
            return Self.describe(error)
        }
    }

    static func describe(_ error: Error) -> String {
        if let m = error as? Message { return m.text }
        if let h = error as? MuseSync.HTTPError {
            switch h.status {
            case 401: return "token 不對，請到「Muse AI 連接」重新連接"
            case 404: return "雲端還是舊版，要先更新 Worker（1.6.0 以上）"
            case 409: return "雲端擋下了大量刪除，資料沒有動"
            case 413: return "資料太大，雲端不收"
            case 507: return "雲端空間滿了"
            default: return "伺服器錯誤（\(h.status)）"
            }
        }
        if error is URLError { return "連不上（沒有網路或網址錯）" }
        return error.localizedDescription
    }
}
