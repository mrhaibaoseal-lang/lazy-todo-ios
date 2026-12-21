import Foundation

/// 和 Worker 的 /api/sync/* 溝通（手機端，用 App token）。
struct DesktopClient {
    var base: String
    var token: String
    var session: URLSession = .shared

    struct Device: Decodable, Identifiable, Equatable {
        var id: String
        var name: String
        /// 毫秒
        var createdAt: Double
        var lastSeen: Double?
    }

    struct Status: Decodable, Equatable {
        var records: Int
        var fileBytes: Double
        var warnBytes: Double
        var maxBytes: Double
    }

    private struct PushBody: Encodable {
        var records: [DesktopRecords.Record]
        var deletes: [DesktopRecords.Key]
        var confirmedDeletes: Bool?
        var done: Bool?
    }

    // MARK: - API

    func push(records: [DesktopRecords.Record] = [], deletes: [DesktopRecords.Key] = [],
              confirmedDeletes: Bool = false, done: Bool = false) async throws {
        let body = PushBody(records: records, deletes: deletes, confirmedDeletes: confirmedDeletes ? true : nil, done: done ? true : nil)
        _ = try await send("POST", "/push", body: try JSONEncoder().encode(body), timeout: 60)
    }

    /// "kind/id" → hash
    func manifest() async throws -> [String: String] {
        struct R: Decodable {
            struct Row: Decodable { var kind: String; var id: String; var hash: String }
            var records: [Row]
        }
        let r = try JSONDecoder().decode(R.self, from: try await send("GET", "/manifest", timeout: 60))
        return Dictionary(r.records.map { ("\($0.kind)/\($0.id)", $0.hash) }, uniquingKeysWith: { a, _ in a })
    }

    func files() async throws -> [String] {
        struct R: Decodable {
            struct Row: Decodable { var path: String }
            var files: [Row]
        }
        return try JSONDecoder().decode(R.self, from: try await send("GET", "/files", timeout: 60)).files.map(\.path)
    }

    /// 雲端現有的全部紀錄（不含已刪的）。
    func pullAll(progress: @MainActor (Int) -> Void) async throws -> [(kind: String, json: String)] {
        struct R: Decodable {
            struct Row: Decodable { var kind: String; var id: String; var deleted: Bool; var json: String?; var large: Bool? }
            var records: [Row]
            var next: Int
            var more: Bool
        }
        var out: [(kind: String, json: String)] = []
        var since = 0
        while true {
            let r = try JSONDecoder().decode(R.self, from: try await send("GET", "/pull?since=\(since)", timeout: 60))
            for row in r.records where !row.deleted {
                if let j = row.json {
                    out.append((row.kind, j))
                } else if row.large == true {
                    let d = try await send("GET", "/record?kind=\(row.kind)&id=\(row.id)", timeout: 60)
                    out.append((row.kind, String(decoding: d, as: UTF8.self)))
                }
            }
            await progress(out.count)
            guard r.more, r.next > since else { return out }
            since = r.next
        }
    }

    func pairCode() async throws -> String {
        struct R: Decodable { var code: String }
        return try JSONDecoder().decode(R.self, from: try await send("POST", "/pair")).code
    }

    func devices() async throws -> [Device] {
        struct R: Decodable { var devices: [Device] }
        return try JSONDecoder().decode(R.self, from: try await send("GET", "/devices")).devices
    }

    func revoke(_ id: String) async throws { _ = try await send("DELETE", "/devices/\(id)") }

    func status() async throws -> Status {
        try JSONDecoder().decode(Status.self, from: try await send("GET", "/status"))
    }

    /// 從檔案直接串流，不整個讀進記憶體。
    func upload(_ path: String, from file: URL, cellular: Bool) async throws {
        var req = try request("PUT", "/file/\(path)", timeout: 300)
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        req.allowsExpensiveNetworkAccess = cellular
        let (_, resp) = try await session.upload(for: req, fromFile: file)
        try Self.check(resp)
    }

    /// 已經有的不覆蓋。
    func download(_ path: String, to dest: URL) async throws {
        let (tmp, resp) = try await session.download(for: try request("GET", "/file/\(path)", timeout: 300))
        defer { try? FileManager.default.removeItem(at: tmp) }
        try Self.check(resp)
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: tmp, to: dest)
    }

    // MARK: - HTTP

    private func request(_ method: String, _ path: String, timeout: TimeInterval) throws -> URLRequest {
        guard let url = URL(string: base + "/api/sync" + path) else { throw MuseSync.HTTPError(status: 0) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return req
    }

    private func send(_ method: String, _ path: String, body: Data? = nil, timeout: TimeInterval = 20) async throws -> Data {
        var req = try request(method, path, timeout: timeout)
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, resp) = try await session.data(for: req)
        try Self.check(resp)
        return data
    }

    private static func check(_ resp: URLResponse) throws {
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw MuseSync.HTTPError(status: status) }
    }
}
