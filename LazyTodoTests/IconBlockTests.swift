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
        // 舊資料沒有 iconSize 這個欄位：把它從編碼結果拿掉再解碼
        let data = try JSONEncoder().encode([Block(.text, text: "hi")])
        var arr = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        arr[0].removeValue(forKey: "iconSize")
        let old = try JSONSerialization.data(withJSONObject: arr)
        let blocks = try JSONDecoder().decode([Block].self, from: old)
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
