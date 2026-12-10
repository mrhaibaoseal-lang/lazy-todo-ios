import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - 本機 AI（iOS 26 Apple Foundation Models）共用層
//
// 原則：
// - 規則（DateParser／TodoInput／MoneyParser／DrawerGuesser）能解決的先用規則，沒把握才問模型。
// - 模型不可用（舊系統、機型不支援、Apple Intelligence 沒開、模型下載中）一律退回規則版，並在功能旁顯示原因。
// - 模型呼叫都包在 `AIEngine` protocol 後面：單元測試／介面測試用假的（模擬器沒有模型）。
// - AI 產生的東西一律先給確認卡再存，原文不覆蓋。

/// 每個 AI 功能的開關（設定 → AI，預設全開）。
enum AIFeature: String, CaseIterable, Identifiable {
    case smartInput, voice, receipt, drawerGuess, noteTidy, semanticSearch, weeklyReview

    var id: String { rawValue }

    var name: String {
        switch self {
        case .smartInput: return "聰明輸入：一句話拆成多件"
        case .voice: return "語音記一筆"
        case .receipt: return "收據、截圖記一筆"
        case .drawerGuess: return "分類猜不到時問 AI"
        case .noteTidy: return "筆記 AI 整理"
        case .semanticSearch: return "搜尋「可能也是」"
        case .weeklyReview: return "每週回顧卡"
        }
    }

    var icon: String {
        switch self {
        case .smartInput: return "text.badge.plus"
        case .voice: return "mic.fill"
        case .receipt: return "doc.text.viewfinder"
        case .drawerGuess: return "tray.full"
        case .noteTidy: return "wand.and.stars"
        case .semanticSearch: return "sparkle.magnifyingglass"
        case .weeklyReview: return "calendar.badge.checkmark"
        }
    }

    /// 這個功能沒有模型也能用（只是比較陽春）。
    var worksWithoutModel: Bool {
        switch self {
        case .voice, .receipt, .weeklyReview: return true
        default: return false
        }
    }

    var key: String { "lazytodo.ai." + rawValue }

    var isOn: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        nonmutating set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

enum LocalAIStatus: Equatable {
    case available, unsupportedOS, deviceNotEligible, notEnabled, modelNotReady, unknown

    var isAvailable: Bool { self == .available }

    /// 顯示在功能旁的一行原因。
    var reason: String {
        switch self {
        case .available: return "本機 AI 可以用（不用網路、免費）"
        case .unsupportedOS: return "需要 iOS 26 以上，先用一般規則"
        case .deviceNotEligible: return "需要 iPhone 15 Pro 以上，先用一般規則"
        case .notEnabled: return "到「設定 → Apple Intelligence 與 Siri」打開後就能用"
        case .modelNotReady: return "Apple 模型下載中，好了就會自動用"
        case .unknown: return "本機 AI 暫時不能用，先用一般規則"
        }
    }
}

/// 模型能做的事。每個 PR 加自己的方法；測試用 `FakeAIEngine`。
protocol AIEngine {
    /// B1：一句話拆成多件。
    func splitInput(_ text: String) async throws -> [AIInputItem]
    /// B4：收據／付款截圖的 OCR 文字 → 店家、合計、日期、類別、品項。
    func readReceipt(_ text: String) async throws -> ReceiptGuess
    /// B3：從抽屜名稱裡挑一個；都不像回 nil。
    func pickDrawer(_ text: String, names: [String]) async throws -> String?
    /// B2：一段筆記（已切段）整理。
    func tidy(_ text: String, mode: TidyMode) async throws -> TidyResult
    /// B7：查詢擴充成 5～8 個同義詞／相關詞。
    func expandQuery(_ query: String) async throws -> [String]
    /// B6：根據程式算好的數字，說一句口語總結。
    func weeklyLine(_ facts: String) async throws -> String
}

enum LocalAI {
    /// 測試或介面測試換成假的引擎（launch 環境變數 LAZYTODO_FAKE_AI=1）。
    static var override: AIEngine? = {
        ProcessInfo.processInfo.environment["LAZYTODO_FAKE_AI"] == "1" ? FakeAIEngine() : nil
    }()

    static var status: LocalAIStatus {
        if override != nil { return .available }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let a = SystemLanguageModel.default.availability
            if case .available = a { return .available }
            if case .unavailable(let r) = a {
                switch r {
                case .deviceNotEligible: return .deviceNotEligible
                case .appleIntelligenceNotEnabled: return .notEnabled
                case .modelNotReady: return .modelNotReady
                @unknown default: return .unknown
                }
            }
            return .unknown
        }
        return .unsupportedOS
        #else
        return .unsupportedOS
        #endif
    }

    /// 這個功能開著、模型也能用 → 回傳引擎；否則 nil（呼叫端退回規則）。
    static func engine(for feature: AIFeature) -> AIEngine? {
        guard feature.isOn else { return nil }
        if let o = override { return o }
        guard status.isAvailable else { return nil }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return AppleAIEngine() }
        #endif
        return nil
    }

    /// 上下文只有約 4K tokens：長文字切段（盡量在換行處切），每段約 `size` 字。
    static func chunks(_ text: String, size: Int = 1500) -> [String] {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > size else { return t.isEmpty ? [] : [t] }
        var out: [String] = []
        var current = ""
        for line in t.components(separatedBy: "\n") {
            if current.count + line.count + 1 > size, !current.isEmpty {
                out.append(current)
                current = ""
            }
            if line.count > size {
                // 一行就超過：硬切
                var rest = Substring(line)
                while rest.count > size {
                    out.append(String(rest.prefix(size)))
                    rest = rest.dropFirst(size)
                }
                current = String(rest)
            } else {
                current += current.isEmpty ? line : "\n" + line
            }
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(current) }
        return out
    }

    static let baseInstructions = """
    你是「懶人待辦」App 裡的小幫手。一律使用繁體中文（台灣用語）。
    只根據使用者給的文字回答，不要編造沒提到的事情、日期或金額。
    """
}

// MARK: - 假引擎（測試、模擬器介面測試用）

struct FakeAIEngine: AIEngine {
    /// 用「，」「、」「還有」「然後」把句子切開，各自用規則猜種類。
    func splitInput(_ text: String) async throws -> [AIInputItem] {
        SmartSplit.ruleSplit(text)
    }

    func readReceipt(_ text: String) async throws -> ReceiptGuess {
        var g = ReceiptReader.fallback(text)
        g.items = text.components(separatedBy: .newlines).filter { MoneyParser.parseLine($0).price != nil && !$0.contains("合計") && !$0.contains("總計") }
            .map { MoneyParser.parseLine($0).title }.filter { !$0.isEmpty }
        return g
    }

    /// 文字裡有抽屜名稱的第一個字就選它（測試用的簡單規則）。
    func pickDrawer(_ text: String, names: [String]) async throws -> String? {
        names.first { n in n.contains(where: { text.contains($0) }) }
    }

    func tidy(_ text: String, mode: TidyMode) async throws -> TidyResult {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        switch mode {
        case .summary: return TidyResult(mode: mode, lines: Array(lines.prefix(3)))
        case .bullets: return TidyResult(mode: mode, lines: lines)
        case .todos: return NoteTidy.ruleTodos(text)
        case .title: return TidyResult(mode: mode, title: String((lines.first ?? "").prefix(15)))
        case .formal: return TidyResult(mode: mode, lines: [text])
        }
    }

    static let synonyms: [String: [String]] = [
        "調光": ["調色", "LUT", "達芬奇", "Color grading"],
        "吃": ["餐廳", "咖啡", "早午餐", "美食"],
    ]

    func expandQuery(_ query: String) async throws -> [String] {
        Self.synonyms.first { query.contains($0.key) }?.value ?? []
    }

    func weeklyLine(_ facts: String) async throws -> String { "這週辛苦了，下週加油。" }
}

// MARK: - Apple 本機模型

#if canImport(FoundationModels)
@available(iOS 26.0, *)
struct AppleAIEngine: AIEngine {
    private func session(_ extra: String = "") -> LanguageModelSession {
        LanguageModelSession(instructions: LocalAI.baseInstructions + (extra.isEmpty ? "" : "\n" + extra))
    }

    func splitInput(_ text: String) async throws -> [AIInputItem] {
        let s = session("""
        使用者在記事 App 的輸入框打了一句話，裡面可能混了好幾件事。把它拆成一件一件：
        - todo：要做的事（交報告、買東西、去哪裡）
        - expense：已經花掉的錢（有金額，像「午餐 120」「計程車花了 250」）
        - reminder：要在某個時間被提醒的事（有幾點幾分）
        - note：想法、靈感、資訊，不用做也不是錢
        phrase 一定要照抄原句裡屬於這件事的那一段（包含日期、時間、金額的字），不要改寫。
        日期不要自己換算，留在 phrase 裡就好。
        """)
        let r = try await s.respond(to: "要拆的句子：\(text)", generating: GenSplit.self)
        return r.content.items.map { (g) -> AIInputItem in
            let kind: AIInputItem.Kind
            switch g.kind {
            case .todo: kind = .todo
            case .expense: kind = .expense
            case .reminder: kind = .reminder
            case .note: kind = .note
            }
            return AIInputItem(kind: kind,
                        title: g.title, phrase: g.phrase, amount: g.amount, category: g.category, list: nil)
        }
    }
}

@available(iOS 26.0, *)
extension AppleAIEngine {
    func readReceipt(_ text: String) async throws -> ReceiptGuess {
        let s = session("""
        下面是收據、發票、或轉帳／LINE Pay／街口付款截圖用文字辨識讀出來的文字（可能有錯字、順序亂）。
        找出：店家名稱、實際付的總金額（合計／總計／付款金額，不是單項）、日期（照抄收據上的寫法）、支出分類、買了哪些品項（只要名稱）。
        看不出來的欄位留空，不要猜。
        """)
        let r = try await s.respond(to: "收據文字：\n\(text)", generating: GenReceipt.self)
        let c = r.content
        var g = ReceiptGuess()
        g.store = c.store
        g.total = c.total
        g.date = c.date.flatMap { ReceiptReader.date(in: $0) }
        g.category = ExpenseCategory.allCases.first { $0.name == c.category } ?? .other
        g.items = c.items
        return g
    }

    func pickDrawer(_ text: String, names: [String]) async throws -> String? {
        let s = session("幫使用者把一則筆記放進最適合的抽屜（分類）。只能從清單裡選一個名稱照抄；都不適合就回答「都不像」。")
        let r = try await s.respond(to: "抽屜：\(names.joined(separator: "、"))\n筆記：\(text.prefix(1200))", generating: GenDrawerPick.self)
        let name = r.content.drawer.trimmingCharacters(in: .whitespacesAndNewlines)
        return DrawerGuesser.match(name, in: names)
    }
}

@available(iOS 26.0, *)
extension AppleAIEngine {
    func tidy(_ text: String, mode: TidyMode) async throws -> TidyResult {
        switch mode {
        case .summary:
            let r = try await session("把使用者的筆記濃縮成最多 3 行重點，每行一句、不超過 30 字。").respond(to: text, generating: GenLines.self)
            return TidyResult(mode: mode, lines: r.content.lines)
        case .bullets:
            let r = try await session("把使用者的筆記整理成條列重點，保留原本的資訊，不要加新內容。每點一句。").respond(to: text, generating: GenLines.self)
            return TidyResult(mode: mode, lines: r.content.lines)
        case .todos:
            let r = try await session("""
            從筆記裡找出使用者要做的事（交作業、買東西、聯絡人、準備器材…）。
            title 用動詞開頭的短句；when 照抄筆記裡提到的日期或時間（例如「12/20」「下週五下午3點」），沒有就不填。沒有要做的事就給空清單。
            """).respond(to: text, generating: GenTodoList.self)
            return TidyResult(mode: mode, todos: r.content.items.map { TidyTodo(title: $0.title, when: $0.when) })
        case .title:
            let r = try await session("幫這則筆記取一個 15 字以內的標題，不要加引號。").respond(to: text, generating: GenTitle.self)
            return TidyResult(mode: mode, title: r.content.title.trimmingCharacters(in: CharacterSet(charactersIn: " 「」\"")))
        case .formal:
            let r = try await session("把使用者的文字改寫成正式、有禮貌的書面語氣（適合寄給老師或客戶），保留所有資訊，不要加新內容。只輸出改寫後的文字。").respond(to: text)
            return TidyResult(mode: mode, lines: [r.content])
        }
    }

    func expandQuery(_ query: String) async throws -> [String] {
        let r = try await session("""
        使用者在自己的筆記 App 裡搜尋。給 5 到 8 個意思相近或相關的搜尋詞（同義詞、常見說法、英文、相關工具名稱），每個 1～4 個詞。
        例：「調光技巧」→ 調色、LUT、達芬奇、Color grading、調色盤。
        """).respond(to: "搜尋：\(query)", generating: GenTerms.self)
        return r.content.terms
    }

    func weeklyLine(_ facts: String) async throws -> String {
        let r = try await session("根據使用者這週的數字，用一句輕鬆、像朋友的口語給他一句總結或提醒，30 字以內，不要列數字清單。").respond(to: facts)
        return r.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

@available(iOS 26.0, *)
@Generable
struct GenLines {
    @Guide(description: "每一行的內容")
    var lines: [String]
}

@available(iOS 26.0, *)
@Generable
struct GenTodoList {
    @Guide(description: "要做的事，沒有就空清單")
    var items: [GenTodo]
}

@available(iOS 26.0, *)
@Generable
struct GenTodo {
    @Guide(description: "動詞開頭的短句，例如「交期末報告」")
    var title: String
    @Guide(description: "筆記裡提到的日期或時間原文；沒有就不填")
    var when: String?
}

@available(iOS 26.0, *)
@Generable
struct GenTitle {
    @Guide(description: "15 字以內的標題")
    var title: String
}

@available(iOS 26.0, *)
@Generable
struct GenTerms {
    @Guide(description: "5 到 8 個相關搜尋詞")
    var terms: [String]
}

@available(iOS 26.0, *)
@Generable
struct GenReceipt {
    @Guide(description: "店家名稱，看不出來就空字串")
    var store: String
    @Guide(description: "實際付的總金額，新台幣整數元")
    var total: Int?
    @Guide(description: "收據上的日期，照抄，例如 2026-12-10 或 115/12/10；沒有就不填")
    var date: String?
    @Guide(description: "分類：吃的、交通、器材租借、道具耗材、場地、印刷、生活、其他")
    var category: String
    @Guide(description: "買的品項名稱，最多 15 個")
    var items: [String]
}

@available(iOS 26.0, *)
@Generable
struct GenDrawerPick {
    @Guide(description: "抽屜名稱（照抄清單裡的一個），或「都不像」")
    var drawer: String
}

@available(iOS 26.0, *)
@Generable
struct GenSplit {
    @Guide(description: "拆出來的每一件事，照原句順序")
    var items: [GenSplitItem]
}

@available(iOS 26.0, *)
@Generable
enum GenSplitKind {
    case todo, expense, reminder, note
}

@available(iOS 26.0, *)
@Generable
struct GenSplitItem {
    @Guide(description: "種類")
    var kind: GenSplitKind
    @Guide(description: "簡短標題，不含日期、時間、金額，例如「交週報」「午餐」")
    var title: String
    @Guide(description: "原句裡屬於這件事的那一段，照抄")
    var phrase: String
    @Guide(description: "金額（新台幣整數元），只有 expense 才填")
    var amount: Int?
    @Guide(description: "支出分類：吃的、交通、器材租借、道具耗材、場地、印刷、生活、其他；只有 expense 才填")
    var category: String?
}
#endif
