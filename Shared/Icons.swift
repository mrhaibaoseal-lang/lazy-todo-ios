import SwiftUI
import UIKit

/// 圖示的參照字串：
///   emoji:<slug>  內建立體圖示　　app:<slug>  常用 App 圖示
///   img:<檔名>    上傳或自己畫的　　sf:<名稱> 或沒有前綴的舊資料＝系統符號
enum IconRef {
    static func emoji(_ slug: String) -> String { "emoji:" + slug }
    static func app(_ slug: String) -> String { "app:" + slug }
    static let uncategorized = "emoji:bookmark_tabs"
}

/// 自己上傳／自己畫的圖示存在 App Group 的 Icons 資料夾。
enum IconStore {
    private static let cache = NSCache<NSString, UIImage>()

    static var directory: URL? {
        guard let base = SharedStore.containerURL else { return nil }
        let dir = base.appendingPathComponent("Icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 存 PNG，回傳可以直接當作 IconRef 的字串。
    static func save(png: Data) -> String? {
        guard let dir = directory else { return nil }
        let name = UUID().uuidString + ".png"
        do {
            try png.write(to: dir.appendingPathComponent(name))
            return "img:" + name
        } catch {
            return nil
        }
    }

    static func load(_ name: String) -> UIImage? {
        if let c = cache.object(forKey: name as NSString) { return c }
        guard let dir = directory, let img = UIImage(contentsOfFile: dir.appendingPathComponent(name).path) else { return nil }
        cache.setObject(img, forKey: name as NSString)
        return img
    }
}

/// 全 App 共用的圖示畫面。
struct IconView: View {
    let ref: String?
    var size: CGFloat = 28

    var body: some View {
        content
            .frame(width: size, height: size)
    }

    @ViewBuilder
    private var content: some View {
        let r = ref ?? IconRef.uncategorized
        if r.hasPrefix("emoji:") {
            Image("e_" + r.dropFirst(6)).resizable().scaledToFit()
        } else if r.hasPrefix("app:") {
            Image("a_" + r.dropFirst(4)).resizable().scaledToFit()
        } else if r.hasPrefix("img:") {
            if let img = IconStore.load(String(r.dropFirst(4))) {
                Image(uiImage: img).resizable().scaledToFit()
            } else {
                Image(systemName: "questionmark.square").resizable().scaledToFit().foregroundStyle(.secondary)
            }
        } else {
            Image(systemName: r.hasPrefix("sf:") ? String(r.dropFirst(3)) : r)
                .resizable().scaledToFit().padding(size * 0.12)
        }
    }
}

/// 筆記來源（Instagram、Threads…）：依網址認出是哪個 App。
enum AppSource {
    private static let hosts: [(String, String)] = [
        ("instagram", "instagram"), ("threads", "threads"), ("line.me", "line"), ("discord", "discord"),
        ("facebook", "facebook"), ("fb.com", "facebook"), ("fb.watch", "facebook"), ("messenger", "messenger"),
        ("youtube", "youtube"), ("youtu.be", "youtube"), ("tiktok", "tiktok"),
        ("x.com", "x"), ("twitter.com", "x"), ("xiaohongshu", "xiaohongshu"), ("xhslink", "xiaohongshu"),
        ("pinterest", "pinterest"), ("pin.it", "pinterest"), ("t.me", "telegram"), ("telegram", "telegram"),
        ("spotify", "spotify"), ("netflix", "netflix"),
        ("maps.app.goo.gl", "googlemaps"), ("goo.gl", "googlemaps"), ("maps.google", "googlemaps"),
        ("notion", "notion"), ("drive.google", "googledrive"), ("mail.google", "gmail"),
        ("shopee", "shopee"), ("foodpanda", "foodpanda"), ("ubereats", "ubereats"),
        ("claude.ai", "claude"), ("bilibili", "bilibili"), ("b23.tv", "bilibili"),
    ]

    static func slug(for url: URL?) -> String? {
        guard let host = url?.host?.lowercased() else { return nil }
        if host == "x.com" || host.hasSuffix(".x.com") { return "x" }
        for (key, slug) in hosts where key != "x.com" && host.contains(key) { return slug }
        return nil
    }

    static func name(forSlug slug: String) -> String {
        IconCatalog.apps.first { $0.slug == slug }?.name ?? slug
    }
}
