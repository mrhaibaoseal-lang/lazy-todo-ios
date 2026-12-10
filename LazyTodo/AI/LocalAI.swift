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
