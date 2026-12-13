import Foundation
import SwiftData
import UIKit

/// 自動備份（2026-12-13，使用者要求「每次更新都先幫我備份，我再安裝」）。
///
/// - 備份放在 App 自己的「文件」資料夾（不在 App Group，別的 App 洗掉 App Group 也不會連備份一起洗掉）：
///   「檔案」App →「我的 iPhone」→「金魚腦」→「金魚腦備份」→「自動備份」。
/// - 每份是一個資料夾：`資料.json`（待辦、筆記、專案…）、`說明.json`（時間、版本、筆數），
///   加上 Photos／PDFs／Icons／Audio 的複本。複本用 `copyItem`，在 iPhone（APFS）上是「複製檔案參照」，
///   幾乎不佔額外空間、也很快。
/// - 什麼時候備份：
///   1. 查到 GitHub 上有比自己新的版本 → 立刻備份一份「更新前」，並跳提醒「已經備份好，可以去 Feather 更新」。
///   2. 有新版還沒裝時，每次切出 App（例如切去 Feather 安裝）都再補一份最新的（距離上一份超過 5 分鐘才做）。
///   3. 平常每天第一次切出 App 時備份一份。
///   4. 點新版本通知（lazytodo://backup）→ 先備份、再打開 Feather。
/// - 只留最近 `keep` 份。
/// - 更新完第一次打開（或資料突然少很多）時，和最近的備份比筆數，少很多就問要不要從備份補回。
@MainActor
final class AutoBackup: ObservableObject {
    static let shared = AutoBackup()

    static let dataFile = "資料.json"
    static let infoFile = "說明.json"
    static let keep = 5
    private static let releasesURL = URL(string: "https://api.github.com/repos/mrhaibaoseal-lang/lazy-todo-ios/releases?per_page=5")!

    private enum Key {
        static let lastCheck = "lazytodo.autoBackup.lastCheck"
        static let remoteBuild = "lazytodo.autoBackup.remoteBuild"
        static let notifiedBuild = "lazytodo.autoBackup.notifiedBuild"
        static let lastRunBuild = "lazytodo.autoBackup.lastRunBuild"
        static let dismissedDrop = "lazytodo.autoBackup.dismissedDrop"
    }

    struct Info: Codable, Equatable {
        var createdAt: Date
        var build: Int
        var version: String
        var reason: String
        var notes: Int
        var todos: Int
        var projects: Int
        var expenses: Int
        var files: Int

        /// 拿來比「資料有沒有突然變少」的總數。
        var total: Int { notes + todos + projects + expenses }
    }

    struct Item: Identifiable, Equatable {
        let url: URL
        let info: Info
        var id: String { url.lastPathComponent }
    }

    enum Notice: Identifiable, Equatable {
        /// 查到新版，已經備份好
        case updateReady(remote: Int, item: Item)
        /// 點了新版本通知：備份完成（或失敗）
        case backedUpForInstall(Item?)
        /// 資料比備份少很多
        case dataDropped(current: Int, item: Item)

        var id: String {
            switch self {
            case .updateReady(let r, _): return "update-\(r)"
            case .backedUpForInstall(let i): return "install-\(i?.id ?? "fail")"
            case .dataDropped(_, let i): return "drop-\(i.id)"
            }
        }
    }

    @Published var notice: Notice?
    @Published private(set) var working = false
    @Published private(set) var items: [Item] = []

    private init() { reload() }

    // MARK: - 版本

    static var currentBuild: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }
    static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    /// GitHub 上查到、比自己新的 build（沒有就是 nil）。
    var pendingUpdate: Int? {
        let r = UserDefaults.standard.integer(forKey: Key.remoteBuild)
        return r > Self.currentBuild ? r : nil
    }

    /// 從 Release 標籤取 build 號：`feather-v0.2.0-150` → 150。
    nonisolated static func build(fromTag tag: String) -> Int? {
        guard tag.hasPrefix("feather-v"), let last = tag.split(separator: "-").last else { return nil }
        return Int(last)
    }

    // MARK: - 資料夾

    static var root: URL? {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        let d = docs.appendingPathComponent("金魚腦備份/自動備份", isDirectory: true)
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// 重新讀一次有哪些備份（新的在前）。
    func reload() {
        items = Self.list()
    }

    static func list() -> [Item] {
        guard let root else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { u in
            guard !u.lastPathComponent.hasSuffix(".tmp"),
                  let d = try? Data(contentsOf: u.appendingPathComponent(infoFile)),
                  let info = try? dec.decode(Info.self, from: d) else { return nil }
            return Item(url: u, info: info)
        }
        .sorted { $0.info.createdAt > $1.info.createdAt }
    }

    // MARK: - 做一份備份

    /// 做一份備份。先寫到 `.tmp` 資料夾，全部完成才改名，所以做到一半被中斷的不會被當成可用的備份。
    @discardableResult
    func backup(_ ctx: ModelContext, reason: String) -> Item? {
        guard !working, let root = Self.root else { return nil }
        working = true
        defer { working = false }
        let fm = FileManager.default
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd-HHmmss"
        let name = "\(df.string(from: Date()))_build\(Self.currentBuild)"
        let tmp = root.appendingPathComponent(name + ".tmp", isDirectory: true)
        let out = root.appendingPathComponent(name, isDirectory: true)
        // 清掉之前沒做完的
        for u in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where u.lastPathComponent.hasSuffix(".tmp") {
            try? fm.removeItem(at: u)
        }
        do {
            try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
            let b = Backup.snapshot(ctx)
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            try enc.encode(b).write(to: tmp.appendingPathComponent(Self.dataFile))
            var files = 0
            if let base = SharedStore.containerURL {
                for f in Backup.folders {
                    let src = base.appendingPathComponent(f, isDirectory: true)
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: src.path, isDirectory: &isDir), isDir.boolValue else { continue }
                    // 整個資料夾複製（APFS 上是參照複製，不會真的多一份）
                    try fm.copyItem(at: src, to: tmp.appendingPathComponent(f, isDirectory: true))
                    files += Backup.filePaths(in: src).count
                }
            }
            let info = Info(createdAt: Date(), build: Self.currentBuild, version: Self.currentVersion, reason: reason,
                            notes: b.notes.count, todos: b.todos.count, projects: b.projects.count,
                            expenses: b.expenses?.count ?? 0, files: files)
            try enc.encode(info).write(to: tmp.appendingPathComponent(Self.infoFile))
            try fm.moveItem(at: tmp, to: out)
            prune()
            reload()
            return items.first { $0.url.lastPathComponent == out.lastPathComponent } ?? Item(url: out, info: info)
        } catch {
            try? fm.removeItem(at: tmp)
            reload()
            return nil
        }
    }

    /// 只留最近幾份；但資料最多的那份一定留著（萬一資料被洗掉，之後每天的備份都是空的，也不會把好的那份擠掉）。
    private func prune() {
        let all = Self.list()
        let biggest = all.max { $0.info.total < $1.info.total }?.id
        for old in all.dropFirst(Self.keep) where old.id != biggest {
            try? FileManager.default.removeItem(at: old.url)
        }
    }

    func delete(_ item: Item) {
        try? FileManager.default.removeItem(at: item.url)
        reload()
    }

    // MARK: - 查新版本

    /// 查 GitHub 上最新的金魚腦 build。20 分鐘內查過就不再查（`force` 例外）。
    /// 查到新版而且還沒提醒過 → 先備份一份，再跳提醒。
    func checkForUpdate(_ ctx: ModelContext, force: Bool = false, notify: Bool = true) async {
        let ud = UserDefaults.standard
        let last = ud.double(forKey: Key.lastCheck)
        guard force || Date().timeIntervalSince1970 - last > 20 * 60 else { return }
        ud.set(Date().timeIntervalSince1970, forKey: Key.lastCheck)
        guard let remote = await Self.fetchLatestBuild() else { return }
        ud.set(remote, forKey: Key.remoteBuild)
        guard remote > Self.currentBuild, ud.integer(forKey: Key.notifiedBuild) != remote else { return }
        guard let item = backup(ctx, reason: "有新版 \(remote)，更新前") else { return }
        ud.set(remote, forKey: Key.notifiedBuild)
        if notify, UIApplication.shared.applicationState == .active {
            notice = .updateReady(remote: remote, item: item)
        }
    }

    nonisolated static func fetchLatestBuild() async -> Int? {
        var req = URLRequest(url: releasesURL, timeoutInterval: 10)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return latestBuild(in: arr)
    }

    nonisolated static func latestBuild(in releases: [[String: Any]]) -> Int? {
        releases
            .filter { ($0["draft"] as? Bool) != true }
            .compactMap { ($0["tag_name"] as? String).flatMap(build(fromTag:)) }
            .max()
    }

    // MARK: - 時機

    /// App 切到背景：有新版沒裝 → 補一份最新的（離開 App 多半就是要去 Feather 裝）；平常每天一份。
    func onBackground(_ ctx: ModelContext) {
        let lastAt = items.first?.info.createdAt ?? .distantPast
        let age = Date().timeIntervalSince(lastAt)
        let reason: String
        if let r = pendingUpdate, age > 5 * 60 {
            reason = "有新版 \(r)，更新前"
        } else if age > 20 * 3600 {
            reason = "每天"
        } else {
            return
        }
        let bg = UIApplication.shared.beginBackgroundTask(withName: "lazytodo.autoBackup")
        backup(ctx, reason: reason)
        UIApplication.shared.endBackgroundTask(bg)
        MuseBackground.schedule()
    }

    /// 點新版本通知（lazytodo://backup）：先備份最新資料，再提示打開 Feather。
    func backupForInstall(_ ctx: ModelContext) {
        let item = backup(ctx, reason: "點了更新通知，更新前")
        notice = .backedUpForInstall(item)
        Task { await checkForUpdate(ctx, force: true, notify: false) }
    }

    /// 背景刷新（iOS 決定時間）：查新版，有就先備份。
    func backgroundRefresh() async {
        let ctx = Persistence.shared.mainContext
        defer { MuseBackground.schedule() }
        await checkForUpdate(ctx, notify: false)
        if items.first.map({ Date().timeIntervalSince($0.info.createdAt) > 20 * 3600 }) ?? true {
            backup(ctx, reason: "每天")
        }
    }

    // MARK: - 更新後檢查

    /// 打開 App 時：和最近一份備份比，資料少很多就提醒可以補回。
    /// - 剛更新完（build 變了）：少超過 20% 就提醒。
    /// - 平常：少一半以上才提醒（例如被別的 App 洗掉）。
    func checkDataAfterLaunch(_ ctx: ModelContext) {
        let ud = UserDefaults.standard
        let lastRun = ud.integer(forKey: Key.lastRunBuild)
        let updated = lastRun != 0 && lastRun != Self.currentBuild
        ud.set(Self.currentBuild, forKey: Key.lastRunBuild)
        guard let latest = items.first, ud.string(forKey: Key.dismissedDrop) != latest.id else { return }
        let current = ((try? ctx.fetchCount(FetchDescriptor<Note>())) ?? 0)
            + ((try? ctx.fetchCount(FetchDescriptor<TodoItem>())) ?? 0)
            + ((try? ctx.fetchCount(FetchDescriptor<Project>())) ?? 0)
            + ((try? ctx.fetchCount(FetchDescriptor<Expense>())) ?? 0)
        if Self.dropped(current: current, backup: latest.info.total, justUpdated: updated) {
            notice = .dataDropped(current: current, item: latest)
        }
    }

    nonisolated static func dropped(current: Int, backup: Int, justUpdated: Bool) -> Bool {
        guard backup >= 3 else { return false }
        let ratio = justUpdated ? 0.8 : 0.5
        return Double(current) < Double(backup) * ratio
    }

    func dismissDrop(_ item: Item) {
        UserDefaults.standard.set(item.id, forKey: Key.dismissedDrop)
    }

    func restore(_ item: Item, into ctx: ModelContext) -> String {
        let msg = Backup.restore(folder: item.url, into: ctx)
        WidgetSync.refresh(ctx)
        return msg
    }

    /// 打開 Feather（使用者自己在 Feather 裡按更新）。
    static func openFeather() {
        if let u = URL(string: "feather://") { UIApplication.shared.open(u) }
    }
}

extension AutoBackup.Info {
    var summary: String { "筆記 \(notes)・待辦 \(todos)・專案 \(projects)・檔案 \(files)" }
}
