import SwiftData
import XCTest
@testable import LazyTodo

@MainActor
final class DesktopSyncTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }
    private var dir: URL!
    private var warning: String?

    override func setUp() async throws {
        container = try Self.makeContainer()
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("desktop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        warning = nil
        FakeCloud.reset()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private static func makeContainer() throws -> ModelContainer {
        let config = ModelConfiguration(schema: Persistence.schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: Persistence.schema, configurations: [config])
    }

    private func makeSync() -> DesktopSync {
        let name = "desktop-test-\(UUID().uuidString)"
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FakeCloud.self]
        let client = DesktopClient(base: "https://fake.test", token: "lta_x", session: URLSession(configuration: config))
        let s = DesktopSync(stateURL: dir.appendingPathComponent("state.json"), defaults: UserDefaults(suiteName: name)!,
                            client: { client }, databaseWarning: { self.warning }, filesBase: { self.dir })
        s.setEnabled(true)
        return s
    }

    private func addNotes(_ n: Int) -> [Note] {
        let all = (0..<n).map { Note(text: "筆記 \($0)") }
        all.forEach(context.insert)
        try? context.save()
        return all
    }

    // MARK: 備份補上的欄位

    func testNewBackupFieldsRoundTrip() throws {
        let d = Drawer(name: "作品"); d.role = "film"
        let p = Project(name: "導演課", kind: "course")
        p.classSlots = "1 09:10-12:00"; p.geminiURL = "https://gemini.google.com/x"; p.termStart = Date(timeIntervalSince1970: 1_790_000_000)
        let m = Milestone(title: "期中", date: Date(timeIntervalSince1970: 1_795_000_000)); m.eventID = "EV1"
        let t = TodoItem(title: "倒垃圾"); t.repeatSpawned = true; t.spawnedNextID = UUID()
        let n = Note(text: "掃描檔"); n.pdfOCRPending = true
        context.insert(d); context.insert(p); context.insert(m); m.project = p; context.insert(t); context.insert(n)
        try context.save()

        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let b = try dec.decode(BackupFile.self, from: enc.encode(Backup.snapshot(context)))

        let other = try Self.makeContainer()
        _ = Backup.apply(b, filesFrom: nil, into: other.mainContext)
        let c = other.mainContext
        XCTAssertEqual(try c.fetch(FetchDescriptor<Drawer>()).first?.role, "film")
        let q = try XCTUnwrap(try c.fetch(FetchDescriptor<Project>()).first)
        XCTAssertEqual(q.classSlots, p.classSlots)
        XCTAssertEqual(q.geminiURL, p.geminiURL)
        XCTAssertEqual(q.termStart, p.termStart)
        XCTAssertEqual(q.milestones.first?.eventID, "EV1")
        let u = try XCTUnwrap(try c.fetch(FetchDescriptor<TodoItem>()).first)
        XCTAssertTrue(u.repeatSpawned)
        XCTAssertEqual(u.spawnedNextID, t.spawnedNextID)
        XCTAssertEqual(try c.fetch(FetchDescriptor<Note>()).first?.pdfOCRPending, true)
    }

    func testOldBackupStillReads() throws {
        let json = """
        {"version":1,"createdAt":"2026-12-01T00:00:00Z","lists":[],"templates":[],"files":{},
         "drawers":[{"id":"11111111-1111-1111-1111-111111111111","name":"舊抽屜","icon":"tray","colorKey":"blue","keywords":[],"sortIndex":0,"createdAt":"2026-12-01T00:00:00Z"}],
         "notes":[{"id":"22222222-2222-2222-2222-222222222222","text":"舊筆記","kindRaw":"text","photoFileNames":[],"createdAt":"2026-12-01T00:00:00Z","updatedAt":"2026-12-01T00:00:00Z","convertedToTodo":false,"visited":false,"isScript":false,"pinned":false,"archived":false,"pdfPages":0}],
         "todos":[{"id":"33333333-3333-3333-3333-333333333333","title":"舊待辦","hasTime":false,"isDone":false,"createdAt":"2026-12-01T00:00:00Z","notes":"","isFlagged":false,"repeatRule":"none","remindOffsets":[],"sortIndex":0,"showInCalendar":true}],
         "projects":[{"id":"44444444-4444-4444-4444-444444444444","name":"舊專案","icon":"x","colorKey":"blue","kindRaw":"film","startLabel":"開拍","deadlineLabel":"交片","remindDays":[],"finished":false,"syncCalendar":false,"createdAt":"2026-12-01T00:00:00Z",
           "milestones":[{"id":"55555555-5555-5555-5555-555555555555","title":"開拍","date":"2026-12-20T00:00:00Z","hasTime":false,"tentative":false,"done":false,"icon":"x","remindEve":true,"remindDay":true,"createdAt":"2026-12-01T00:00:00Z"}]}]}
        """
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        _ = Backup.apply(try dec.decode(BackupFile.self, from: Data(json.utf8)), filesFrom: nil, into: context)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Drawer>()).first?.role, "")
        XCTAssertEqual(try context.fetch(FetchDescriptor<Note>()).first?.pdfOCRPending, false)
        XCTAssertEqual(try context.fetch(FetchDescriptor<TodoItem>()).first?.repeatSpawned, false)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Project>()).first?.classSlots, "")
        XCTAssertEqual(try context.fetch(FetchDescriptor<Milestone>()).count, 1)
    }

    // MARK: 紀錄

    func testRecordsAreStableAndComplete() throws {
        let p = Project(name: "畢製"); context.insert(p)
        for i in 0..<5 {
            let m = Milestone(title: "\(i)", date: Date(timeIntervalSince1970: 1_790_000_000))
            context.insert(m); m.project = p
        }
        context.insert(Drawer(name: "a")); context.insert(TodoList(name: "b")); context.insert(TodoItem(title: "c"))
        context.insert(Expense(amount: 1, title: "d")); context.insert(GearItem(name: "e", group: "f", icon: "g")); context.insert(GearKit(name: "h"))
        context.insert(PromptTemplate(name: "i", body: "j", scope: "k", sortIndex: 0, builtinKey: nil))
        context.insert(UserTemplate(name: "l", blocks: []))
        let n = Note(text: "x")
        var img = Block(.image)
        img.photo = "ABC-1.jpg"
        n.blocksData = try JSONEncoder().encode([img])
        n.pdfFileName = "DEF-2.pdf"
        context.insert(n)
        try context.save()

        let a = try DesktopRecords.build(Backup.snapshot(context)), b = try DesktopRecords.build(Backup.snapshot(context))
        XCTAssertEqual(a.records, b.records)
        XCTAssertEqual(Set(a.records.map(\.kind)), ["drawer", "list", "note", "todo", "project", "expense", "gear", "gearkit", "prompt", "template"])
        XCTAssertTrue(a.records.allSatisfy { $0.hash.count == 64 && $0.id == $0.id.uppercased() })
        XCTAssertTrue(a.fileNames.isSuperset(of: ["ABC-1.jpg", "t_ABC-1.jpg", "DEF-2.pdf", "t_DEF-2.jpg"]))

        let back = DesktopRecords.assemble(a.records.map { ($0.kind, $0.json) })
        XCTAssertEqual(back.unreadable, 0)
        XCTAssertEqual(try DesktopRecords.build(back.backup).records.sorted { $0.key < $1.key }, a.records.sorted { $0.key < $1.key })
    }

    func testSafePaths() {
        XCTAssertTrue(DesktopRecords.isSafe(path: "Photos/t_ABC-1.jpg"))
        for bad in ["Audio/a.m4a", "Photos/../x.jpg", "Photos/.hidden", "Photos/a/b.jpg", "Photos/", "/Photos/a.jpg", "a.jpg"] {
            XCTAssertFalse(DesktopRecords.isSafe(path: bad), bad)
        }
    }

    func testBatches() {
        let r = (0..<450).map { DesktopRecords.Record(kind: "note", id: "\($0)", hash: "h", json: "{}") }
        XCTAssertEqual(DesktopRecords.batches(r).map(\.count), [200, 200, 50])
        let big = DesktopRecords.Record(kind: "note", id: "big", hash: "h", json: String(repeating: "x", count: 2_000_000))
        XCTAssertEqual(DesktopRecords.batches([r[0], big, r[1]]).map(\.count), [1, 1, 1])
    }

    // MARK: 防清空

    func testPlanGuardsDeletes() {
        func rec(_ i: Int) -> DesktopRecords.Record { .init(kind: "note", id: "\(i)", hash: "h", json: "{}") }
        let all = (0..<20).map(rec)
        let sent = Dictionary(uniqueKeysWithValues: all.map { ($0.key, $0.hash) })
        func plan(_ keep: Int, unverified: Bool = false, confirmed: Set<String> = []) -> DesktopRecords.Plan {
            DesktopRecords.plan(Array(all.prefix(keep)), sent: sent, unverified: unverified, confirmed: confirmed)
        }
        XCTAssertEqual(plan(20), DesktopRecords.Plan())
        XCTAssertEqual(plan(11).deletes.count, 9)
        XCTAssertEqual(plan(10).blocked.count, 10)
        XCTAssertTrue(plan(10).deletes.isEmpty)
        XCTAssertEqual(plan(19, unverified: true).blocked.count, 1)

        // 只認使用者確認的那幾筆：確認 10 筆之後又全部不見，多出來的要重新問
        let yes = plan(0, confirmed: Set(plan(10).blocked))
        XCTAssertEqual(yes.deletes.count, 10)
        XCTAssertEqual(yes.blocked.count, 10)
        XCTAssertTrue(yes.confirmed)

        // 筆記待辦變 0：就算不到 10 筆也要問
        let few = Dictionary(uniqueKeysWithValues: all.prefix(3).map { ($0.key, $0.hash) })
        XCTAssertEqual(DesktopRecords.plan([], sent: few, unverified: false, confirmed: []).blocked.count, 3)
    }

    // MARK: 整個流程（假的雲端）

    func testUploadsOnceThenOnlyChanges() async throws {
        let notes = addNotes(3)
        let s = makeSync()
        await s.sync(context: context)
        XCTAssertNil(s.lastError)
        XCTAssertEqual(FakeCloud.sent.count, 3)
        XCTAssertEqual(FakeCloud.done, 1)

        FakeCloud.uploads = 0
        await s.sync(context: context)
        XCTAssertEqual(FakeCloud.uploads, 0, "沒改就不重送")
        XCTAssertEqual(FakeCloud.done, 2, "沒東西送也要報到")

        notes[0].text = "改過"
        context.delete(notes[1])
        try context.save()
        await s.sync(context: context)
        XCTAssertEqual(FakeCloud.uploads, 1)
        XCTAssertEqual(FakeCloud.sent.count, 2)
        XCTAssertTrue(s.blockedDeletes.isEmpty)
    }

    func testWipedPhoneNeverClearsCloudUntilConfirmed() async throws {
        let notes = addNotes(12)
        let s = makeSync()
        await s.sync(context: context)
        notes.forEach(context.delete)
        try context.save()
        await s.sync(context: context)
        XCTAssertEqual(FakeCloud.sent.count, 12, "雲端要留著")
        XCTAssertEqual(s.blockedDeletes.count, 12)
        XCTAssertTrue(s.showDeleteCard)
        s.hideDeleteCard()
        XCTAssertFalse(s.showDeleteCard)

        await s.confirmDeletes(context: context)
        XCTAssertNil(s.lastError)
        XCTAssertTrue(FakeCloud.sent.isEmpty)
        XCTAssertTrue(s.blockedDeletes.isEmpty)
    }

    func testReinstallAsksAndRestoresFromCloud() async throws {
        let notes = addNotes(2)
        let ids = Set(notes.map(\.id))
        await makeSync().sync(context: context)
        // 重裝：資料和紀錄都沒了
        notes.forEach(context.delete)
        try context.save()
        let s = makeSync()
        await s.sync(context: context)
        XCTAssertEqual(FakeCloud.sent.count, 2)
        XCTAssertEqual(s.blockedDeletes.count, 2)

        _ = await s.restoreFromCloud(context: context)
        XCTAssertEqual(Set(try context.fetch(FetchDescriptor<Note>()).map(\.id)), ids)
        await s.sync(context: context)
        XCTAssertNil(s.lastError)
        XCTAssertTrue(s.blockedDeletes.isEmpty)
        XCTAssertEqual(FakeCloud.sent.count, 2)
    }

    func testBrokenDatabaseUploadsNothing() async throws {
        _ = addNotes(1)
        warning = "資料庫打不開"
        let s = makeSync()
        await s.sync(context: context)
        XCTAssertNotNil(s.lastError)
        XCTAssertEqual(FakeCloud.requests, 0)
    }

    func testFailedPushIsSentAgain() async throws {
        _ = addNotes(1)
        let s = makeSync()
        FakeCloud.failPush = true
        await s.sync(context: context)
        XCTAssertNotNil(s.lastError)
        XCTAssertEqual(FakeCloud.done, 0)
        FakeCloud.failPush = false
        await s.sync(context: context)
        XCTAssertNil(s.lastError)
        XCTAssertEqual(FakeCloud.sent.count, 1)
    }

    func testInboxAppliedDuringUploadDelaysDone() async throws {
        _ = addNotes(1)
        let s = makeSync()
        FakeCloud.onFirstUpload = { s.inboxWillApply() }
        await s.sync(context: context)
        XCTAssertEqual(FakeCloud.done, 1)
        XCTAssertEqual(FakeCloud.pushesBeforeDone, 2, "第一輪不能報到")
    }

    func testUploadsOnlyFilesInUse() async throws {
        let photos = dir.appendingPathComponent("Photos")
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        for f in ["A-1.jpg", "t_A-1.jpg", "other-app.jpg"] { try Data("x".utf8).write(to: photos.appendingPathComponent(f)) }
        let n = Note(text: "有照片"); n.photoFileNames = ["A-1.jpg"]
        context.insert(n)
        try context.save()
        let s = makeSync()
        await s.sync(context: context)
        XCTAssertNil(s.lastError)
        XCTAssertEqual(FakeCloud.files, ["Photos/A-1.jpg", "Photos/t_A-1.jpg"])
    }

    func testDesktopSourceName() throws {
        let item = try JSONDecoder().decode(MuseInboxItem.self, from: Data(#"{"id":"a","kind":"action","title":"刪除","source":"desktop"}"#.utf8))
        XCTAssertEqual(MuseConfirm.pending(item, reason: "delete", in: context).sourceName, "電腦版")
    }
}

/// 假的 Worker：只做 /api/sync 手機端用到的幾條。
final class FakeCloud: URLProtocol {
    nonisolated(unsafe) static var sent: [String: DesktopRecords.Record] = [:]
    nonisolated(unsafe) static var files: Set<String> = []
    nonisolated(unsafe) static var uploads = 0
    nonisolated(unsafe) static var done = 0
    nonisolated(unsafe) static var requests = 0
    nonisolated(unsafe) static var pushes = 0
    nonisolated(unsafe) static var pushesBeforeDone = 0
    nonisolated(unsafe) static var failPush = false
    nonisolated(unsafe) static var onFirstUpload: (@MainActor () -> Void)?

    static func reset() {
        sent = [:]; files = []; uploads = 0; done = 0; requests = 0; pushes = 0; pushesBeforeDone = 0
        failPush = false; onFirstUpload = nil
    }

    private struct Push: Decodable {
        var records: [DesktopRecords.Record]
        var deletes: [DesktopRecords.Key]
        var confirmedDeletes: Bool?
        var done: Bool?
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.requests += 1
        let (status, body) = answer()
        let resp = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func readBody() -> Data {
        if let b = request.httpBody { return b }
        guard let s = request.httpBodyStream else { return Data() }
        s.open()
        defer { s.close() }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = s.read(&buf, maxLength: buf.count)
            guard n > 0 else { return out }
            out.append(contentsOf: buf[0..<n])
        }
    }

    private func answer() -> (Int, String) {
        let path = request.url!.path.replacingOccurrences(of: "/api/sync", with: "")
        if request.httpMethod == "PUT", path.hasPrefix("/file/") {
            Self.files.insert(String(path.dropFirst("/file/".count)))
            return (200, "{}")
        }
        switch path {
        case "/manifest":
            return (200, json(["records": Self.sent.values.map { ["kind": $0.kind, "id": $0.id, "hash": $0.hash] }]))
        case "/files":
            return (200, json(["files": Self.files.map { ["path": $0, "size": 1] as [String: Any] }]))
        case "/pull":
            let rows = Self.sent.values.map { ["kind": $0.kind, "id": $0.id, "deleted": false, "json": $0.json] as [String: Any] }
            return (200, json(["records": rows, "next": 1, "more": false]))
        case "/push":
            if Self.failPush { return (500, "{}") }
            guard let p = try? JSONDecoder().decode(Push.self, from: readBody()) else { return (400, "{}") }
            if p.deletes.count >= 10 && p.confirmedDeletes != true { return (409, "{}") }
            for r in p.records { Self.sent["\(r.kind)/\(r.id)"] = r }
            for d in p.deletes { Self.sent["\(d.kind)/\(d.id)"] = nil }
            Self.uploads += p.records.count
            Self.pushes += 1
            if !p.records.isEmpty, let f = Self.onFirstUpload {
                Self.onFirstUpload = nil
                DispatchQueue.main.sync { MainActor.assumeIsolated { f() } }
            }
            if p.done == true {
                Self.done += 1
                Self.pushesBeforeDone = Self.pushes
            }
            return (200, "{}")
        default:
            return (404, "{}")
        }
    }

    private func json(_ o: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self)
    }
}
