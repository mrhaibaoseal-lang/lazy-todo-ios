import Foundation
import SwiftData

/// B3 分類猜得更準：關鍵字沒把握（沒命中或兩個抽屜同分）才問模型。
/// 分享選單（記憶體有限）只用規則；App 回前景時再對「剛收進來、還沒分類」的筆記補猜。
@MainActor
enum DrawerAI {
    private static let triedKey = "lazytodo.ai.drawerTried"

    private static var tried: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: triedKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue.suffix(300)), forKey: triedKey) }
    }

    static func needsHelp(_ note: Note, drawers: [Drawer]) -> Bool {
        guard note.kindRaw != "pdf", !note.isGone else { return false }
        let text = [note.linkTitle ?? "", note.text].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else { return false }
        return note.drawer == nil || !DrawerGuesser.isConfident(text: text, drawers: drawers)
    }

    /// 問模型；換了抽屜就回傳新抽屜（沒換、不能用、使用者已經自己改過都回 nil）。
    static func refine(_ note: Note, in ctx: ModelContext) async -> Drawer? {
        let drawers = (try? ctx.fetch(FetchDescriptor<Drawer>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        guard !drawers.isEmpty, needsHelp(note, drawers: drawers),
              let engine = LocalAI.engine(for: .drawerGuess) else { return nil }
        let before = note.drawer?.id
        tried.insert(note.id.uuidString)
        let text = [note.linkTitle ?? "", note.text].filter { !$0.isEmpty }.joined(separator: "\n")
        guard let name = try? await engine.pickDrawer(text, names: drawers.map(\.name)),
              let d = drawers.first(where: { $0.name == name }) else { return nil }
        // 等模型的時候使用者自己改了（或刪了）→ 不動
        guard !note.isGone, note.drawer?.id == before, d.id != before else { return nil }
        note.drawer = d
        try? ctx.save()
        return d
    }

    /// App 回前景：最近一天收進來、還沒分類、沒問過的筆記補猜（一次最多 5 則）。回傳最後一則換了的。
    static func sweep(in ctx: ModelContext) async -> (Note, Drawer)? {
        guard LocalAI.engine(for: .drawerGuess) != nil else { return nil }
        let since = Date().addingTimeInterval(-86_400)
        let fd = FetchDescriptor<Note>(predicate: #Predicate { $0.createdAt > since }, sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        let done = tried
        let candidates = ((try? ctx.fetch(fd)) ?? []).filter { $0.drawer == nil && !$0.archived && !done.contains($0.id.uuidString) }
        var last: (Note, Drawer)?
        for n in candidates.prefix(5) {
            if let d = await refine(n, in: ctx) { last = (n, d) }
        }
        return last
    }
}
