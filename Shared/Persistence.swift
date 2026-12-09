import Foundation
import SwiftData

/// SwiftData 容器：資料放在 App Group 容器裡（小工具、分享選單讀得到）。
/// 不能用 CloudKit（FlareStore 憑證沒有這個能力），所以資料只存本機。
enum Persistence {
    static let schema = Schema([Drawer.self, Note.self, TodoItem.self, UserTemplate.self, Project.self, Milestone.self, TodoList.self])

    static let shared: ModelContainer = {
        if SharedStore.containerURL != nil {
            let config = ModelConfiguration(
                schema: schema,
                groupContainer: .identifier(SharedStore.appGroupID),
                cloudKitDatabase: .none
            )
            if let c = try? ModelContainer(for: schema, configurations: [config]) { return c }
        }
        // App Group 沒帶到時退回 App 自己的沙盒，至少 App 還能用。
        let local = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        if let c = try? ModelContainer(for: schema, configurations: [local]) { return c }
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

    @MainActor
    static func seedIfNeeded(_ context: ModelContext) {
        let count = (try? context.fetchCount(FetchDescriptor<Drawer>())) ?? 0
        guard count == 0 else { migrateIcons(context); return }
        for (i, s) in specs.enumerated() {
            context.insert(Drawer(name: s.name, icon: s.icon, colorKey: s.colorKey, keywords: s.keywords, sortIndex: i))
        }
        try? context.save()
    }
}
