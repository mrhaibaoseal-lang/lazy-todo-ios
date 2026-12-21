import XCTest
@testable import LazyTodo

/// 自動備份：新版判斷、資料變少判斷、檔案列舉、lazytodo://backup。
final class AutoBackupTests: XCTestCase {
    func testBuildFromTag() {
        XCTAssertEqual(AutoBackup.build(fromTag: "feather-v0.2.0-150"), 150)
        XCTAssertNil(AutoBackup.build(fromTag: "v1.0"))
        XCTAssertNil(AutoBackup.build(fromTag: "feather-v0.2.0-abc"))
    }

    func testLatestBuildSkipsDrafts() {
        let rel: [[String: Any]] = [
            ["tag_name": "feather-v0.2.0-148", "draft": false],
            ["tag_name": "feather-v0.2.0-160", "draft": true],
            ["tag_name": "feather-v0.2.0-150"],
            ["tag_name": "something-else"],
        ]
        XCTAssertEqual(AutoBackup.latestBuild(in: rel), 150)
        XCTAssertNil(AutoBackup.latestBuild(in: []))
    }

    func testDropped() {
        // 剛更新：少超過 20% 就提醒
        XCTAssertTrue(AutoBackup.dropped(current: 70, backup: 100, justUpdated: true))
        XCTAssertFalse(AutoBackup.dropped(current: 85, backup: 100, justUpdated: true))
        // 平常：少一半以上才提醒
        XCTAssertFalse(AutoBackup.dropped(current: 70, backup: 100, justUpdated: false))
        XCTAssertTrue(AutoBackup.dropped(current: 0, backup: 100, justUpdated: false))
        // 備份本來就幾乎沒東西：不提醒
        XCTAssertFalse(AutoBackup.dropped(current: 0, backup: 2, justUpdated: true))
    }

    func testFilePathsIncludesSubfolders() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir.appendingPathComponent("abc"), withIntermediateDirectories: true)
        try Data("a".utf8).write(to: dir.appendingPathComponent("one.jpg"))
        try Data("b".utf8).write(to: dir.appendingPathComponent("abc/seg-000.m4a"))
        defer { try? fm.removeItem(at: dir) }
        XCTAssertEqual(Backup.filePaths(in: dir), ["abc/seg-000.m4a", "one.jpg"])
    }

    func testBackupLink() {
        XCTAssertEqual(AppRouter.link(for: URL(string: "lazytodo://backup")!), .backup)
        XCTAssertEqual(AppRouter.link(for: URL(string: "lazytodo://backup?x=delete")!), .backup)
    }
}
