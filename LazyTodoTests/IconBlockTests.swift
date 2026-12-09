import XCTest
@testable import LazyTodo

final class IconBlockTests: XCTestCase {
    func testIconBlockRoundTrip() throws {
        var b = Block(.icon)
        b.icon = IconRef.emoji("airplane")
        b.iconSize = 2
        let data = try JSONEncoder().encode([b])
        let back = try JSONDecoder().decode([Block].self, from: data)
        XCTAssertEqual(back.first?.type, .icon)
        XCTAssertEqual(back.first?.icon, "emoji:airplane")
        XCTAssertEqual(back.first?.iconSize, 2)
    }

    func testOldBlocksWithoutIconSizeStillDecode() throws {
        let json = #"[{"id":"11111111-1111-1111-1111-111111111111","type":"text","text":"hi"}]"#
        let blocks = try JSONDecoder().decode([Block].self, from: Data(json.utf8))
        XCTAssertEqual(blocks.first?.text, "hi")
        XCTAssertNil(blocks.first?.iconSize)
    }

    func testIconBlockDoesNotAddSearchText() {
        var icon = Block(.icon)
        icon.icon = IconRef.emoji("cake")
        let blocks = [Block(.text, text: "生日"), icon]
        XCTAssertEqual(blocks.plainText, "生日")
    }
}
