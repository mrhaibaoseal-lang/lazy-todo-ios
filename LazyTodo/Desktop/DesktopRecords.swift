import CryptoKit
import Foundation

/// 電腦版同步的資料處理（格式見 docs/desktop-sync.md）。純計算，不碰資料庫也不碰網路。
enum DesktopRecords {
    struct Record: Codable, Equatable {
        var kind: String
        var id: String
        var hash: String
        var json: String
        var key: String { "\(kind)/\(id)" }
    }

    struct Key: Codable, Equatable {
        var kind: String
        var id: String

        init(kind: String, id: String) { self.kind = kind; self.id = id }
        /// "note/<uuid>" → Key
        init?(_ key: String) {
            let p = key.split(separator: "/", maxSplits: 1).map(String.init)
            guard p.count == 2 else { return nil }
            kind = p[0]; id = p[1]
        }
    }

    // MARK: - 備份格式 ↔ 一筆一筆的紀錄

    /// 內容沒變，每次產生的 JSON 和 hash 都要一樣（所以 key 要排序）。
    static func record<T: Encodable>(_ kind: String, _ id: UUID, _ dto: T) throws -> Record {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(dto)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return Record(kind: kind, id: id.uuidString, hash: hash, json: String(decoding: data, as: UTF8.self))
    }

    /// 轉成要上傳的紀錄，以及它們用到的檔案名稱。
    static func build(_ b: BackupFile) throws -> (records: [Record], fileNames: Set<String>) {
        var all: [Record] = []
        all += try b.drawers.map { try record("drawer", $0.id, $0) }
        all += try b.lists.map { try record("list", $0.id, $0) }
        all += try b.projects.map { try record("project", $0.id, $0) }
        all += try b.notes.map { try record("note", $0.id, $0) }
        all += try b.todos.map { try record("todo", $0.id, $0) }
        all += try (b.expenses ?? []).map { try record("expense", $0.id, $0) }
        all += try (b.gearItems ?? []).map { try record("gear", $0.id, $0) }
        all += try (b.gearKits ?? []).map { try record("gearkit", $0.id, $0) }
        all += try (b.prompts ?? []).map { try record("prompt", $0.id, $0) }
        all += try b.templates.map { try record("template", $0.id, $0) }

        // 萬一有兩筆同 id，固定留同一筆，不然每次都會當成有改
        var at: [String: Int] = [:]
        var unique: [Record] = []
        for r in all {
            if let i = at[r.key] {
                if r.json > unique[i].json { unique[i] = r }
            } else {
                at[r.key] = unique.count
                unique.append(r)
            }
        }

        var names = Set<String>()
        for r in unique { names.formUnion(fileNames(in: r.json)) }
        // 區塊內容在 JSON 裡是 base64，要另外看
        for d in b.notes.compactMap(\.blocksData) + b.templates.compactMap(\.blocksData) {
            names.formUnion(fileNames(in: String(decoding: d, as: UTF8.self)))
        }
        return (unique, names)
    }

    /// 雲端的紀錄組回備份格式（「從雲端補回」）。看不懂的跳過並計數。
    static func assemble(_ rows: [(kind: String, json: String)]) -> (backup: BackupFile, unreadable: Int) {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var b = BackupFile()
        var bad = 0
        func read<T: Decodable>(_ json: String, _ add: (T) -> Void) {
            if let v = try? dec.decode(T.self, from: Data(json.utf8)) { add(v) } else { bad += 1 }
        }
        var expenses: [ExpenseDTO] = [], gear: [GearItemDTO] = [], kits: [GearKitDTO] = [], prompts: [PromptDTO] = []
        for r in rows {
            switch r.kind {
            case "drawer": read(r.json) { (v: DrawerDTO) in b.drawers.append(v) }
            case "list": read(r.json) { (v: TodoListDTO) in b.lists.append(v) }
            case "project": read(r.json) { (v: ProjectDTO) in b.projects.append(v) }
            case "note": read(r.json) { (v: NoteDTO) in b.notes.append(v) }
            case "todo": read(r.json) { (v: TodoDTO) in b.todos.append(v) }
            case "template": read(r.json) { (v: TemplateDTO) in b.templates.append(v) }
            case "expense": read(r.json) { (v: ExpenseDTO) in expenses.append(v) }
            case "gear": read(r.json) { (v: GearItemDTO) in gear.append(v) }
            case "gearkit": read(r.json) { (v: GearKitDTO) in kits.append(v) }
            case "prompt": read(r.json) { (v: PromptDTO) in prompts.append(v) }
            default: bad += 1
            }
        }
        b.expenses = expenses; b.gearItems = gear; b.gearKits = kits; b.prompts = prompts
        return (b, bad)
    }

    // MARK: - 這次要送什麼

    struct Plan: Equatable {
        var upload: [Record] = []
        /// 可以送的刪除（"kind/id"）
        var deletes: [String] = []
        /// 先擋下來、等使用者確認的刪除
        var blocked: [String] = []
        /// deletes 裡有使用者按過確認的
        var confirmed = false
    }

    /// 一次少這麼多筆就先問（Worker 也擋同樣的數字）。
    static let askDeletes = 10

    /// - sent：上次送到雲端的（"kind/id" → hash）
    /// - unverified：sent 是從雲端清單抄來的（第一次、重裝、重新打開同步）。這時手機少了的不一定是使用者刪的，一律先問。
    /// - confirmed：使用者剛按了「一起刪」的那些。只認那幾筆，之後又少的重新判斷。
    static func plan(_ records: [Record], sent: [String: String], unverified: Bool, confirmed: Set<String>) -> Plan {
        let now = Set(records.map(\.key))
        let missing = sent.keys.filter { !now.contains($0) }.sorted()
        let approved = missing.filter { confirmed.contains($0) }
        let rest = missing.filter { !confirmed.contains($0) }
        let main = { (k: String) in k.hasPrefix("note/") || k.hasPrefix("todo/") }
        let emptied = !now.contains(where: main) && sent.keys.contains(where: main)
        let block = !rest.isEmpty && (rest.count >= askDeletes || emptied || unverified)
        return Plan(upload: records.filter { sent[$0.key] != $0.hash },
                    deletes: block ? approved : missing,
                    blocked: block ? rest : [],
                    confirmed: !approved.isEmpty)
    }

    /// 分批：一批最多 200 筆、約 900 KB；單筆超過就自己一批。
    static func batches(_ records: [Record], maxCount: Int = 200, maxBytes: Int = 900_000) -> [[Record]] {
        var out: [[Record]] = []
        var part: [Record] = []
        var size = 0
        for r in records {
            // JSON 放進字串裡，引號要再跳脫一次，粗估多兩成
            let n = r.json.utf8.count * 6 / 5 + 200
            if !part.isEmpty, part.count >= maxCount || size + n > maxBytes {
                out.append(part)
                part = []; size = 0
            }
            part.append(r)
            size += n
        }
        if !part.isEmpty { out.append(part) }
        return out
    }

    // MARK: - 檔案

    /// 錄音不上傳。
    static let folders = ["Photos", "PDFs", "Icons"]

    private static let nameInText = try! NSRegularExpression(pattern: "(?<![A-Za-z0-9_-])[A-Za-z0-9_-]{1,190}\\.(?:jpg|jpeg|png|pdf)", options: .caseInsensitive)

    /// 文字裡出現的檔名，連同縮圖的檔名。
    static func fileNames(in text: String) -> Set<String> {
        let ns = text as NSString
        var out = Set<String>()
        for m in nameInText.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let name = ns.substring(with: m.range)
            out.insert(name)
            out.insert("t_" + (name.hasSuffix(".pdf") ? String(name.dropLast(4)) + ".jpg" : name))
        }
        return out
    }

    /// 路徑只收「資料夾/檔名」，和 Worker 的規則一樣；從雲端下載時也靠它擋掉奇怪的路徑。
    static func isSafe(path: String) -> Bool {
        let p = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 2, folders.contains(p[0]) else { return false }
        return p[1].range(of: "^[A-Za-z0-9_][A-Za-z0-9_.-]{0,199}$", options: .regularExpression) != nil
    }

    /// 手機上、而且資料有用到的檔案。
    /// App Group 是所有自製 App 共用的，同名資料夾裡可能有別的 App 的檔案，所以不能整個資料夾都傳。
    static func localFiles(in base: URL, names: Set<String>) -> [String] {
        folders.flatMap { f in
            ((try? FileManager.default.contentsOfDirectory(atPath: base.appendingPathComponent(f).path)) ?? [])
                .filter { names.contains($0) }
                .map { "\(f)/\($0)" }
        }
        .filter(isSafe(path:))
        .sorted()
    }
}
