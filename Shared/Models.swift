import Foundation
import SwiftData

/// 抽屜：筆記的分類。名稱、圖示、顏色、關鍵字都可以使用者自己改。
@Model
final class Drawer {
    var id: UUID = UUID()
    var name: String = ""
    var icon: String = "tray"          // SF Symbols 名稱
    var colorKey: String = "blue"      // 對應 DrawerColor
    var keywords: [String] = []        // 自動歸類關鍵字
    var sortIndex: Int = 0
    var createdAt: Date = Date()

    @Relationship(deleteRule: .nullify, inverse: \Note.drawer)
    var notes: [Note] = []

    init(name: String, icon: String = "tray", colorKey: String = "blue", keywords: [String] = [], sortIndex: Int = 0) {
        self.name = name
        self.icon = icon
        self.colorKey = colorKey
        self.keywords = keywords
        self.sortIndex = sortIndex
    }
}

/// 筆記：文字或網址（之後會加照片、畫板）。
@Model
final class Note {
    var id: UUID = UUID()
    var text: String = ""
    var kindRaw: String = "text"       // text / url / photo
    var urlString: String? = nil
    var linkTitle: String? = nil
    var sourceName: String? = nil      // Instagram / Threads / 網頁…
    var photoFileNames: [String] = []
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var dueDate: Date? = nil
    var convertedToTodo: Bool = false
    var visited: Bool = false          // 「去過了／已處理」
    var drawer: Drawer? = nil
    var blocksData: Data? = nil        // 區塊式內容（JSON）
    var iconName: String? = nil
    var coverColorKey: String? = nil
    var isScript: Bool = false         // 劇本模式
    var archived: Bool = false         // 收起來（草稿 3 天沒動、使用者選「收起來」）
    var coverStyle: String? = nil      // color / icon / photo
    var coverPhoto: String? = nil

    init(text: String) {
        self.text = text
    }
}

/// 待辦。
@Model
final class TodoItem {
    var id: UUID = UUID()
    var title: String = ""
    var dueDate: Date? = nil
    var hasTime: Bool = false
    var isDone: Bool = false
    var doneAt: Date? = nil
    var createdAt: Date = Date()
    var sourceNoteID: UUID? = nil

    init(title: String, dueDate: Date? = nil, hasTime: Bool = false) {
        self.title = title
        self.dueDate = dueDate
        self.hasTime = hasTime
    }
}

extension Note {
    var url: URL? { urlString.flatMap(URL.init(string:)) }
    var sourceSlug: String? { AppSource.slug(for: url) }

    private var lines: [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// 卡片標題：網址筆記優先用網頁標題，否則取第一行。
    var headline: String {
        if let t = linkTitle, !t.isEmpty { return t }
        let first = lines.first ?? ""
        if first.isEmpty && !photoFileNames.isEmpty { return "照片" }
        if kindRaw == "url", first == urlString, let s = sourceName { return s }
        return first
    }

    /// 卡片內文：標題之外的其餘文字（網址本身不重複顯示）。
    var bodyText: String {
        var rest = lines
        if linkTitle == nil || linkTitle?.isEmpty == true { rest = Array(rest.dropFirst()) }
        if let u = urlString { rest.removeAll { $0 == u } }
        return rest.joined(separator: "\n")
    }
}

/// 使用者自己存的範本（從一則筆記「存成範本」）。
@Model
final class UserTemplate {
    var id: UUID = UUID()
    var name: String = ""
    var icon: String = "emoji:memo"
    var summary: String = ""
    var blocksData: Data? = nil
    var isScript: Bool = false
    var drawerName: String? = nil
    var createdAt: Date = Date()

    init(name: String, icon: String = "emoji:memo", summary: String = "", blocks: [Block], isScript: Bool = false, drawerName: String? = nil) {
        self.name = name
        self.icon = icon
        self.summary = summary
        self.blocksData = try? JSONEncoder().encode(blocks)
        self.isScript = isScript
        self.drawerName = drawerName
    }

    var blocks: [Block] {
        guard let d = blocksData else { return [] }
        return (try? JSONDecoder().decode([Block].self, from: d)) ?? []
    }
}
