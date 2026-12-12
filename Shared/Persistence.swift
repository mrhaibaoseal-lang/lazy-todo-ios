import Foundation
import SwiftData

/// SwiftData 容器：資料放在 App Group 容器裡（小工具、分享選單讀得到）。
/// 不能用 CloudKit（FlareStore 憑證沒有這個能力），所以資料只存本機。
enum Persistence {
    static let schema = Schema([Drawer.self, Note.self, TodoItem.self, UserTemplate.self, Project.self, Milestone.self, TodoList.self,
                                Expense.self, GearItem.self, GearKit.self, PromptTemplate.self])

    /// 沒能打開正常的資料庫時的說明（App 會在今日頁顯示，不會默默換成一個空的資料庫讓人以為資料不見）。
    nonisolated(unsafe) static var warning: String?

    /// 金魚腦專屬的資料庫檔（2026-12-13 起）。
    /// 不能用 SwiftData 預設的 default.store：Feather 簽名會讓每個自製 App 都拿到同一個 App Group，
    /// 別的 App（世新課表、健身）用預設設定就會打開同一個 default.store，把金魚腦的資料表改掉。
    static var groupStoreURL: URL? {
        guard let base = SharedStore.containerURL else { return nil }
        let dir = base.appendingPathComponent("Library/Application Support/LazyTodo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("LazyTodo.store")
    }

    /// App 自己沙盒裡的備用位置（明確指定，不用預設值，預設值一樣會跑到 App Group）。
    static var sandboxStoreURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("LazyTodo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("LazyTodo.store")
    }

    static let shared: ModelContainer = {
        if let url = groupStoreURL {
            let config = ModelConfiguration("LazyTodo", schema: schema, url: url, cloudKitDatabase: .none)
            do {
                return try ModelContainer(for: schema, configurations: [config])
            } catch {
                warning = "資料庫打不開（\(error.localizedDescription)）。原本的資料還在手機裡，請先不要刪 App，把這段截圖給我。"
            }
        } else {
            warning = "這次安裝沒帶到 App Group，資料暫時存在 App 自己的空間，小工具和分享選單讀不到。"
        }
        // App Group 沒帶到時退回 App 自己的沙盒，至少 App 還能用。
        if let url = sandboxStoreURL,
           let c = try? ModelContainer(for: schema, configurations: [ModelConfiguration("LazyTodoLocal", schema: schema, url: url, cloudKitDatabase: .none)]) {
            return c
        }
        warning = (warning ?? "") + "（目前是暫存模式，關掉 App 資料就會不見）"
        let memory = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try! ModelContainer(for: schema, configurations: [memory])
    }()
}

/// 預設抽屜（第一次開 App 時建立）。
enum DrawerDefaults {
    struct Spec {
        let name: String
        let icon: String
        let colorKey: String
        let keywords: [String]
    }

    static let specs: [Spec] = [
        Spec(name: "期限", icon: "emoji:calendar_spiral", colorKey: "red",
             keywords: ["考試", "期限", "截止", "報告", "作業", "繳交", "deadline", "到期"]),
        Spec(name: "想去想吃", icon: "emoji:steaming_bowl", colorKey: "orange",
             keywords: ["餐廳", "咖啡", "好吃", "景點", "想吃", "想去", "宵夜", "甜點", "打卡", "美食", "早午餐", "吃到飽"]),
        Spec(name: "拍片", icon: "emoji:clapper", colorKey: "purple",
             keywords: ["機位", "分鏡", "器材", "拍攝", "鏡頭", "劇本", "場景", "演員", "拍片", "腳本"]),
        Spec(name: "技巧", icon: "emoji:magic_wand", colorKey: "teal",
             keywords: ["調光", "剪輯", "技巧", "教學", "LUT", "Premiere", "DaVinci", "特效", "AI", "教程", "tutorial"]),
        Spec(name: "靈感", icon: "emoji:light_bulb", colorKey: "yellow",
             keywords: ["點子", "靈感", "想法", "idea", "創意"]),
        Spec(name: "草稿", icon: "emoji:memo", colorKey: "gray",
             keywords: ["提示詞", "prompt", "草稿", "Prompt"]),
        Spec(name: "要買", icon: "emoji:shopping_bags", colorKey: "green",
             keywords: ["買", "購", "下單", "蝦皮", "折扣", "價格", "優惠", "momo"]),
    ]

    /// 舊版預設抽屜用的是系統符號，換成立體圖示（使用者自己改過的不動）。
    private static let legacyIcons: [String: String] = [
        "期限": "calendar.badge.clock", "想去想吃": "fork.knife", "拍片": "film", "技巧": "wand.and.stars",
        "靈感": "lightbulb", "草稿": "doc.text", "要買": "cart",
    ]

    @MainActor
    static func migrateIcons(_ context: ModelContext) {
        let drawers = (try? context.fetch(FetchDescriptor<Drawer>())) ?? []
        var changed = false
        for d in drawers where !d.icon.contains(":") {
            if let old = legacyIcons[d.name], old == d.icon, let spec = specs.first(where: { $0.name == d.name }) {
                d.icon = spec.icon
                changed = true
            }
        }
        if changed { try? context.save() }
    }

    /// 舊資料：還沒有任何抽屜標某種用途時，把預設名稱的那個抽屜標上（之後改名也認得）。
    @MainActor
    static func migrateRoles(_ context: ModelContext) {
        let drawers = (try? context.fetch(FetchDescriptor<Drawer>(sortBy: [SortDescriptor(\.sortIndex)]))) ?? []
        var changed = false
        for r in DrawerRole.allCases where !drawers.contains(where: { $0.role == r.rawValue }) {
            if let d = drawers.first(where: { $0.role.isEmpty && $0.name == r.defaultName }) {
                d.role = r.rawValue
                changed = true
            }
        }
        if changed { try? context.save() }
    }

    @MainActor
    static func seedIfNeeded(_ context: ModelContext) {
        let count = (try? context.fetchCount(FetchDescriptor<Drawer>())) ?? 0
        guard count == 0 else { migrateIcons(context); migrateRoles(context); return }
        for (i, s) in specs.enumerated() {
            let d = Drawer(name: s.name, icon: s.icon, colorKey: s.colorKey, keywords: s.keywords, sortIndex: i)
            d.role = DrawerRole.allCases.first { $0.defaultName == s.name }?.rawValue ?? ""
            context.insert(d)
        }
        try? context.save()
    }
}
