import Foundation
import SwiftData

/// C3 提示詞庫：交給大 AI（Gemini／Muse／ChatGPT…）時用的提示詞。電腦版之後共用同一份。
@Model
final class PromptTemplate {
    var id: UUID = UUID()
    var name: String = ""
    var body: String = ""
    var scope: String = "all"          // note／project／class／all
    var sortIndex: Int = 0
    var builtinKey: String? = nil      // 內建的（可以改、可以刪）
    var createdAt: Date = Date()

    init(name: String, body: String, scope: String = "all", sortIndex: Int = 0, builtinKey: String? = nil) {
        self.name = name
        self.body = body
        self.scope = scope
        self.sortIndex = sortIndex
        self.builtinKey = builtinKey
    }
}

enum PromptScope: String, CaseIterable, Identifiable {
    case all, note, project, `class`
    var id: String { rawValue }
    var name: String {
        switch self {
        case .all: return "全部"
        case .note: return "筆記"
        case .project: return "專案"
        case .class: return "課堂"
        }
    }
}

/// 提示詞代入：{標題} {內容} {專案} {日期} {類型} {拍攝日} {地點} {人數}。
enum PromptFill {
    static let placeholders = ["{標題}", "{內容}", "{專案}", "{日期}", "{類型}", "{拍攝日}", "{地點}", "{人數}"]

    static func fill(_ body: String, values: [String: String]) -> String {
        var out = body
        for p in placeholders {
            let key = String(p.dropFirst().dropLast())
            out = out.replacingOccurrences(of: p, with: values[key] ?? "")
        }
        // 提示詞沒放 {內容}：內容接在最後面
        if !body.contains("{內容}"), let c = values["內容"], !c.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out += "\n\n---\n" + c
        }
        // 空的代入值留下的「：」行收乾淨
        return out.components(separatedBy: "\n")
            .filter { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                return !(t.hasSuffix("：") && t.count <= 6)
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 這個提示詞要使用者另外填哪些（內容、標題等 App 自己帶）。
    static func askFields(_ body: String) -> [String] {
        ["地點", "人數"].filter { body.contains("{\($0)}") }
    }
}

enum PromptDefaults {
    struct Spec { let key, name, scope, body: String }

    static let specs: [Spec] = [
        Spec(key: "class", name: "整理成課堂筆記", scope: "class", body: """
        幫我做成課堂筆記，用繁體中文、Markdown：
        - 「# 」標題寫這堂課的主題
        - 「## 」分小節，條列重點；每一點後面標錄音的時間 [分:秒]，例如 [12:34]
        - 我標 ★ 的時間點是老師講的重點，要特別整理
        - 最後固定一段「## 作業與考試」，每行寫成「- 項目｜M/D｜補充」，沒有就寫「無」

        課名：{專案}
        日期：{日期}

        {內容}
        """),
        Spec(key: "shots", name: "劇本拆鏡頭表", scope: "note", body: """
        把下面的劇本拆成鏡頭表，用 Markdown 表格，欄位：鏡號｜場景｜景別｜運鏡｜內容｜備註。

        《{標題}》
        {內容}
        """),
        Spec(key: "gear", name: "列器材清單", scope: "project", body: """
        我要拍{類型}，拍攝日 {拍攝日}，地點：{地點}，{人數} 人。
        請用 Markdown 在「## 器材」底下列出要帶的器材，一個一行（- 開頭），只寫器材名稱。

        專案：{專案}
        {內容}
        """),
        Spec(key: "summary", name: "摘要成重點", scope: "all", body: """
        把下面的內容摘要成重點（Markdown 條列）。有日期或要做的事，另外列在「## 待辦」，日期寫成 M/D。

        《{標題}》
        {內容}
        """),
        Spec(key: "letter", name: "改寫成正式信", scope: "all", body: """
        把下面的內容改寫成一封正式、有禮貌的信（給老師或客戶），保留所有資訊。

        {內容}
        """),
    ]

    static let seededKey = "lazytodo.prompts.seeded"

    /// 第一次用時放進內建提示詞（之後使用者刪掉的不會再長回來）。
    @MainActor
    static func seedIfNeeded(_ ctx: ModelContext) {
        upgradeClassPrompt(ctx)
        guard !UserDefaults.standard.bool(forKey: seededKey) else { return }
        let existing = Set(((try? ctx.fetch(FetchDescriptor<PromptTemplate>())) ?? []).compactMap(\.builtinKey))
        for (i, s) in specs.enumerated() where !existing.contains(s.key) {
            ctx.insert(PromptTemplate(name: s.name, body: s.body, scope: s.scope, sortIndex: i, builtinKey: s.key))
        }
        try? ctx.save()
        UserDefaults.standard.set(true, forKey: seededKey)
    }

    /// 第一版「整理成課堂筆記」（使用者沒改過的話）換成新版：帶 [分:秒] 時間標籤、固定「## 作業與考試」格式，貼回時才抓得到日期。
    static let oldClassBody = """
    幫我做成課堂筆記：用 Markdown，# 標題、## 重點小節、條列重點。
    最後另外列「## 作業／考試」，每項寫上日期（寫成 M/D）。

    課名：{專案}
    日期：{日期}

    {內容}
    """

    @MainActor
    static func upgradeClassPrompt(_ ctx: ModelContext) {
        let key = "lazytodo.prompts.classV2"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard let spec = specs.first(where: { $0.key == "class" }) else { return }
        let all = (try? ctx.fetch(FetchDescriptor<PromptTemplate>())) ?? []
        for p in all where p.builtinKey == "class" && p.body.trimmingCharacters(in: .whitespacesAndNewlines) == oldClassBody {
            p.body = spec.body
        }
        try? ctx.save()
    }
}
