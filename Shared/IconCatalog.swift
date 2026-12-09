import Foundation

// 此檔由素材產生：立體圖示來自 Microsoft Fluent Emoji 3D（MIT 授權，經 @lobehub/fluent-emoji-3d 取得）；
// App 圖示的圖形來自 Simple Icons（CC0），商標屬於各公司，只用來標示「這則來自哪個 App」。

struct EmojiInfo: Identifiable {
    let slug: String
    let name: String
    let category: String
    let keywords: String
    var id: String { slug }
    var ref: String { "emoji:" + slug }
}

struct AppIconInfo: Identifiable {
    let slug: String
    let name: String
    var id: String { slug }
    var ref: String { "app:" + slug }
}

enum IconCatalog {
    static let categories = ["生活", "學習與工作", "創作", "興趣與其他"]

    static let emoji: [EmojiInfo] = [
        EmojiInfo(slug: "calendar_spiral", name: "行事曆", category: "學習與工作", keywords: "行事曆 期限 日期"),
        EmojiInfo(slug: "steaming_bowl", name: "熱湯麵", category: "生活", keywords: "吃 麵 美食 餐廳"),
        EmojiInfo(slug: "clapper", name: "場記板", category: "創作", keywords: "拍片 電影 導演"),
        EmojiInfo(slug: "magic_wand", name: "魔法棒", category: "創作", keywords: "技巧 魔法 特效"),
        EmojiInfo(slug: "light_bulb", name: "燈泡", category: "創作", keywords: "靈感 點子 想法"),
        EmojiInfo(slug: "memo", name: "便條", category: "學習與工作", keywords: "草稿 筆記 記事"),
        EmojiInfo(slug: "shopping_bags", name: "購物袋", category: "生活", keywords: "要買 購物"),
        EmojiInfo(slug: "books", name: "書", category: "學習與工作", keywords: "書 課堂 讀書"),
        EmojiInfo(slug: "bookmark_tabs", name: "書籤頁", category: "學習與工作", keywords: "書籤 分頁"),
        EmojiInfo(slug: "clipboard", name: "剪貼簿", category: "學習與工作", keywords: "剪貼簿 清單"),
        EmojiInfo(slug: "couch", name: "沙發", category: "生活", keywords: "沙發 休息 耍廢"),
        EmojiInfo(slug: "house", name: "房子", category: "生活", keywords: "家 房子"),
        EmojiInfo(slug: "pizza", name: "披薩", category: "生活", keywords: "披薩 吃"),
        EmojiInfo(slug: "coffee", name: "咖啡", category: "生活", keywords: "咖啡 飲料"),
        EmojiInfo(slug: "cart", name: "購物車", category: "生活", keywords: "購物車 買"),
        EmojiInfo(slug: "gift", name: "禮物", category: "生活", keywords: "禮物 紀念日"),
        EmojiInfo(slug: "heart", name: "愛心", category: "生活", keywords: "愛心 喜歡 女友"),
        EmojiInfo(slug: "cake", name: "蛋糕", category: "生活", keywords: "生日 蛋糕 紀念日"),
        EmojiInfo(slug: "airplane", name: "飛機", category: "生活", keywords: "旅行 飛機"),
        EmojiInfo(slug: "money_bag", name: "錢袋", category: "生活", keywords: "錢 薪水 帳"),
        EmojiInfo(slug: "bed", name: "床", category: "生活", keywords: "睡覺 床"),
        EmojiInfo(slug: "paw", name: "腳印", category: "生活", keywords: "寵物 動物"),
        EmojiInfo(slug: "sparkles", name: "閃亮", category: "生活", keywords: "閃亮 美化"),
        EmojiInfo(slug: "pencil", name: "鉛筆", category: "學習與工作", keywords: "寫 鉛筆 作業"),
        EmojiInfo(slug: "laptop", name: "筆電", category: "學習與工作", keywords: "電腦 程式 App"),
        EmojiInfo(slug: "briefcase", name: "公事包", category: "學習與工作", keywords: "工作 上班"),
        EmojiInfo(slug: "graduation", name: "畢業帽", category: "學習與工作", keywords: "學校 畢業"),
        EmojiInfo(slug: "calendar", name: "日曆", category: "學習與工作", keywords: "日曆 日期"),
        EmojiInfo(slug: "pushpin", name: "圖釘", category: "學習與工作", keywords: "釘選 重要"),
        EmojiInfo(slug: "alarm", name: "鬧鐘", category: "學習與工作", keywords: "鬧鐘 提醒"),
        EmojiInfo(slug: "chart", name: "上升圖表", category: "學習與工作", keywords: "圖表 數據"),
        EmojiInfo(slug: "movie_camera", name: "攝影機", category: "創作", keywords: "攝影機 拍攝"),
        EmojiInfo(slug: "camera", name: "相機", category: "創作", keywords: "相機 照片"),
        EmojiInfo(slug: "microphone", name: "麥克風", category: "創作", keywords: "麥克風 錄音"),
        EmojiInfo(slug: "palette", name: "調色盤", category: "創作", keywords: "畫畫 設計 色彩"),
        EmojiInfo(slug: "music", name: "音符", category: "創作", keywords: "音樂 歌"),
        EmojiInfo(slug: "headphone", name: "耳機", category: "創作", keywords: "耳機 音樂"),
        EmojiInfo(slug: "film_frames", name: "底片", category: "創作", keywords: "底片 影片 剪輯"),
        EmojiInfo(slug: "gamepad", name: "遊戲手把", category: "興趣與其他", keywords: "遊戲 電動"),
        EmojiInfo(slug: "soccer", name: "足球", category: "興趣與其他", keywords: "足球 運動"),
        EmojiInfo(slug: "basketball", name: "籃球", category: "興趣與其他", keywords: "籃球 運動"),
        EmojiInfo(slug: "bicycle", name: "腳踏車", category: "興趣與其他", keywords: "腳踏車 運動"),
        EmojiInfo(slug: "mountain", name: "山", category: "興趣與其他", keywords: "爬山 山"),
        EmojiInfo(slug: "tent", name: "帳篷", category: "興趣與其他", keywords: "露營 帳篷"),
        EmojiInfo(slug: "star", name: "星星", category: "興趣與其他", keywords: "星星 最愛"),
        EmojiInfo(slug: "fire", name: "火", category: "興趣與其他", keywords: "熱門 火"),
        EmojiInfo(slug: "rocket", name: "火箭", category: "興趣與其他", keywords: "火箭 新創"),
        EmojiInfo(slug: "trophy", name: "獎盃", category: "興趣與其他", keywords: "獎盃 比賽"),
        EmojiInfo(slug: "gem", name: "鑽石", category: "興趣與其他", keywords: "鑽石 珍貴"),
        EmojiInfo(slug: "robot", name: "機器人", category: "興趣與其他", keywords: "機器人 AI"),
    ]

    static let apps: [AppIconInfo] = [
        AppIconInfo(slug: "instagram", name: "Instagram"),
        AppIconInfo(slug: "threads", name: "Threads"),
        AppIconInfo(slug: "line", name: "LINE"),
        AppIconInfo(slug: "discord", name: "Discord"),
        AppIconInfo(slug: "facebook", name: "Facebook"),
        AppIconInfo(slug: "messenger", name: "Messenger"),
        AppIconInfo(slug: "youtube", name: "YouTube"),
        AppIconInfo(slug: "tiktok", name: "TikTok"),
        AppIconInfo(slug: "x", name: "X"),
        AppIconInfo(slug: "xiaohongshu", name: "小紅書"),
        AppIconInfo(slug: "pinterest", name: "Pinterest"),
        AppIconInfo(slug: "telegram", name: "Telegram"),
        AppIconInfo(slug: "spotify", name: "Spotify"),
        AppIconInfo(slug: "netflix", name: "Netflix"),
        AppIconInfo(slug: "googlemaps", name: "Google 地圖"),
        AppIconInfo(slug: "notion", name: "Notion"),
        AppIconInfo(slug: "googledrive", name: "雲端硬碟"),
        AppIconInfo(slug: "gmail", name: "Gmail"),
        AppIconInfo(slug: "shopee", name: "蝦皮"),
        AppIconInfo(slug: "foodpanda", name: "foodpanda"),
        AppIconInfo(slug: "ubereats", name: "Uber Eats"),
        AppIconInfo(slug: "davinciresolve", name: "DaVinci Resolve"),
        AppIconInfo(slug: "claude", name: "Claude"),
        AppIconInfo(slug: "bilibili", name: "bilibili"),
    ]
}
