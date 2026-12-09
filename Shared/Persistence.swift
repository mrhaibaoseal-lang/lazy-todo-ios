import Foundation
import SwiftData

/// SwiftData 容器：資料放在 App Group 容器裡（小工具、分享選單讀得到）。
/// 不能用 CloudKit（FlareStore 憑證沒有這個能力），所以資料只存本機。
enum Persistence {
    static let schema = Schema([Drawer.self, Note.self, TodoItem.self, UserTemplate.self])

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
        Spec(name: "期限", icon: "calendar.badge.clock", colorKey: "red",
             keywords: ["考試", "期限", "截止", "報告", "作業", "繳交", "deadline", "到期"]),
        Spec(name: "想去想吃", icon: "fork.knife", colorKey: "orange",
             keywords: ["餐廳", "咖啡", "好吃", "景點", "想吃", "想去", "宵夜", "甜點", "打卡", "美食", "早午餐", "吃到飽"]),
        Spec(name: "拍片", icon: "film", colorKey: "purple",
             keywords: ["機位", "分鏡", "器材", "拍攝", "鏡頭", "劇本", "場景", "演員", "拍片", "腳本"]),
        Spec(name: "技巧", icon: "wand.and.stars", colorKey: "teal",
             keywords: ["調光", "剪輯", "技巧", "教學", "LUT", "Premiere", "DaVinci", "特效", "AI", "教程", "tutorial"]),
        Spec(name: "靈感", icon: "lightbulb", colorKey: "yellow",
             keywords: ["點子", "靈感", "想法", "idea", "創意"]),
        Spec(name: "草稿", icon: "doc.text", colorKey: "gray",
             keywords: ["提示詞", "prompt", "草稿", "Prompt"]),
        Spec(name: "要買", icon: "cart", colorKey: "green",
             keywords: ["買", "購", "下單", "蝦皮", "折扣", "價格", "優惠", "momo"]),
    ]

    @MainActor
    static func seedIfNeeded(_ context: ModelContext) {
        let count = (try? context.fetchCount(FetchDescriptor<Drawer>())) ?? 0
        guard count == 0 else { return }
        for (i, s) in specs.enumerated() {
            context.insert(Drawer(name: s.name, icon: s.icon, colorKey: s.colorKey, keywords: s.keywords, sortIndex: i))
        }
        try? context.save()
    }
}
