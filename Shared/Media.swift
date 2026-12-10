import UIKit
import ImageIO
import Vision
import LinkPresentation
import SwiftData

/// 照片：存在 App Group 容器的 Photos 資料夾（小工具、分享選單、App 都讀得到）。
/// 原圖縮到長邊 2048、JPEG 0.8，另外存一張長邊 400 的縮圖（檔名前面加 t_）。
enum PhotoStore {
    static var directory: URL? {
        guard let base = SharedStore.containerURL else { return nil }
        let dir = base.appendingPathComponent("Photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        let srcOpts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithData(data as CFData, srcOpts as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// 存一張照片，回傳檔名；失敗回 nil。
    static func save(data: Data) -> String? {
        guard let dir = directory,
              let full = downsample(data, maxPixel: 2048),
              let fullData = full.jpegData(compressionQuality: 0.8),
              let thumb = downsample(data, maxPixel: 400),
              let thumbData = thumb.jpegData(compressionQuality: 0.8)
        else { return nil }
        let name = UUID().uuidString + ".jpg"
        do {
            try fullData.write(to: dir.appendingPathComponent(name))
            try thumbData.write(to: dir.appendingPathComponent("t_" + name))
            return name
        } catch {
            return nil
        }
    }

    static func load(_ name: String, thumb: Bool = false) -> UIImage? {
        guard let dir = directory else { return nil }
        return UIImage(contentsOfFile: dir.appendingPathComponent(thumb ? "t_" + name : name).path)
    }

    static func delete(_ name: String) {
        guard let dir = directory else { return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("t_" + name))
    }

    static func totalBytes() -> Int {
        guard let dir = directory,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])
        else { return 0 }
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}

/// 在手機上辨識圖片裡的文字（中文、英文）。
enum OCR {
    static func recognize(_ image: UIImage) async -> String {
        guard let cg = image.cgImage else { return "" }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.usesLanguageCorrection = true
                let supported = (try? req.supportedRecognitionLanguages()) ?? []
                let wanted = ["zh-Hant", "zh-Hans", "en-US"].filter { supported.contains($0) }
                if !wanted.isEmpty { req.recognitionLanguages = wanted }
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                try? handler.perform([req])
                let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                cont.resume(returning: lines.joined(separator: "\n"))
            }
        }
    }
}

/// 抓網頁標題和縮圖（IG／Threads 常常抓不到，抓不到就只顯示網址）。
enum LinkMeta {
    @MainActor
    static func fetch(_ url: URL) async -> (title: String?, image: Data?) {
        let provider = LPMetadataProvider()
        provider.timeout = 6
        guard let meta = try? await provider.startFetchingMetadata(for: url) else { return (nil, nil) }
        var data: Data?
        if let ip = meta.imageProvider { data = await loadImageData(ip) }
        return (meta.title, data)
    }

    private static func loadImageData(_ ip: NSItemProvider) async -> Data? {
        await withCheckedContinuation { cont in
            ip.loadObject(ofClass: UIImage.self) { obj, _ in
                cont.resume(returning: (obj as? UIImage)?.jpegData(compressionQuality: 0.8))
            }
        }
    }
}

extension Note {
    /// 這則筆記用到的所有照片檔名（舊式照片＋編輯器的圖片區塊）。
    var allPhotoNames: [String] {
        func names(_ bs: [Block]) -> [String] {
            bs.flatMap { b in (b.photo.map { [$0] } ?? []) + names(b.children) }
        }
        return photoFileNames + names(blocks) + (coverPhoto.map { [$0] } ?? [])
    }

    /// 刪除這則筆記用到的照片檔（別的筆記還在用的不刪，例如「複製一份」的引用）。
    @MainActor
    func removeUnusedPhotos(in context: ModelContext) {
        let mine = Set(allPhotoNames)
        guard !mine.isEmpty else { return }
        let others = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        var used = Set<String>()
        for n in others where n.id != id { used.formUnion(n.allPhotoNames) }
        for name in mine where !used.contains(name) { PhotoStore.delete(name) }
    }
}

/// 商品網址：盡量抓標題與價錢（蝦皮、momo 等有 og 標籤的網頁）；抓不到就只回傳 nil。
enum ProductMeta {
    static func fetch(_ url: URL) async -> (title: String?, price: Int?) {
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let html = String(data: data.prefix(600_000), encoding: .utf8) else { return (nil, nil) }
        return parse(html)
    }

    static func parse(_ html: String) -> (title: String?, price: Int?) {
        func meta(_ prop: String) -> String? {
            let p1 = "<meta[^>]+(?:property|name|itemprop)=[\"']\(prop)[\"'][^>]*content=[\"']([^\"']*)[\"']"
            let p2 = "<meta[^>]+content=[\"']([^\"']*)[\"'][^>]*(?:property|name|itemprop)=[\"']\(prop)[\"']"
            for p in [p1, p2] {
                guard let re = try? NSRegularExpression(pattern: p, options: .caseInsensitive) else { continue }
                let ns = html as NSString
                if let m = re.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) {
                    return ns.substring(with: m.range(at: 1))
                }
            }
            return nil
        }
        let title = meta("og:title")
        let raw = meta("product:price:amount") ?? meta("og:price:amount") ?? meta("price")
        let price = raw.flatMap { s -> Int? in
            let digits = s.replacingOccurrences(of: ",", with: "").split(separator: ".").first.map(String.init) ?? ""
            return Int(digits.filter(\.isNumber))
        }
        return (title?.isEmpty == true ? nil : title, (price ?? 0) > 0 ? price : nil)
    }
}
