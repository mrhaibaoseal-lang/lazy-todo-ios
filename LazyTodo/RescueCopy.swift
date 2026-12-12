import Foundation

/// 2026-12-13 救資料用：在 App 打開資料庫之前，把 App Group 裡的 SQLite 原檔
/// （default.store、-wal、-shm 等）原封不動複製到 App 的「文件」資料夾，
/// 使用者可以在「檔案」App →「我的 iPhone」→「金魚腦」→「資料庫救援」裡拿到。
/// 只複製，不讀、不改原檔。只做一次（第一次打開這一版時的狀態最重要）。
enum RescueCopy {
    private static let doneKey = "lazytodo.rescueCopy.v1"

    static func run() {
        let ud = UserDefaults.standard
        guard !ud.bool(forKey: doneKey) else { return }
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let out = docs.appendingPathComponent("資料庫救援/\(f.string(from: Date()))", isDirectory: true)
        try? fm.createDirectory(at: out, withIntermediateDirectories: true)

        var log: [String] = ["App Group：\(SharedStore.appGroupID)"]
        var sources: [(String, URL)] = []
        if let base = SharedStore.containerURL {
            sources.append(("group", base.appendingPathComponent("Library/Application Support", isDirectory: true)))
        }
        if let app = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            sources.append(("app", app))
        }
        for (tag, dir) in sources {
            let names = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? []
            log.append("[\(tag)] \(dir.path)")
            for name in names.sorted() {
                let src = dir.appendingPathComponent(name)
                let size = (try? fm.attributesOfItem(atPath: src.path)[.size] as? Int) ?? -1
                log.append("  \(name)  \(size) bytes")
                guard name.contains(".store") || name.hasSuffix(".sqlite") || name.contains("-wal") || name.contains("-shm") else { continue }
                do {
                    try fm.copyItem(at: src, to: out.appendingPathComponent("\(tag)_\(name)"))
                } catch {
                    log.append("  複製失敗：\(error.localizedDescription)")
                }
            }
        }
        try? log.joined(separator: "\n").write(to: out.appendingPathComponent("清單.txt"), atomically: true, encoding: .utf8)
        ud.set(true, forKey: doneKey)
    }
}
