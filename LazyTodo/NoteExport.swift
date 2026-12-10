import SwiftUI
import UIKit

/// 把筆記輸出成 PDF（照排版放文字、圖片、機位圖、分鏡），給「分享」用。
enum NoteExport {
    private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)   // A4
    private static let margin: CGFloat = 40

    @MainActor
    static func pdf(_ note: Note) -> URL? {
        // PDF 筆記：直接分享原檔
        if note.kindRaw == "pdf", let n = note.pdfFileName, let dir = PDFStore.directory {
            let u = dir.appendingPathComponent(n)
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }

        let title = note.headline.isEmpty ? "筆記" : note.headline
        let safe = title.prefix(40).replacingOccurrences(of: "/", with: "－").replacingOccurrences(of: ":", with: "：")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).pdf")

        let renderer = UIGraphicsPDFRenderer(bounds: page)
        do {
            try renderer.writePDF(to: url) { ctx in
                var w = Writer(ctx: ctx)
                w.newPage()
                w.text(title, font: .systemFont(ofSize: 22, weight: .bold))
                w.gap(6)
                if note.hasBlocks {
                    w.blocks(note.blocks)
                } else {
                    for name in note.photoFileNames {
                        if let img = PhotoStore.load(name, thumb: false) { w.image(img) }
                    }
                    let body = note.text.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
                    if !body.isEmpty { w.text(body, font: .systemFont(ofSize: 12)) }
                    if let u = note.url { w.text(u.absoluteString, font: .systemFont(ofSize: 10), color: .systemBlue) }
                }
            }
            return url
        } catch {
            return nil
        }
    }

    private struct Writer {
        let ctx: UIGraphicsPDFRendererContext
        var y: CGFloat = 0
        var width: CGFloat { page.width - margin * 2 }

        mutating func newPage() {
            ctx.beginPage()
            y = margin
        }

        mutating func ensure(_ h: CGFloat) {
            if y + h > page.height - margin { newPage() }
        }

        mutating func gap(_ h: CGFloat) { y += h }

        mutating func text(_ s: String, font: UIFont, color: UIColor = .black, indent: CGFloat = 0) {
            guard !s.isEmpty else { return }
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            let attr = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
            // 長段落一行一行放，才能跨頁
            let lines = s.components(separatedBy: "\n")
            if lines.count > 1 {
                for l in lines { text(l.isEmpty ? " " : l, font: font, color: color, indent: indent) }
                return
            }
            let w = width - indent
            let h = ceil(attr.boundingRect(with: CGSize(width: w, height: .greatestFiniteMagnitude),
                                           options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
            ensure(h)
            attr.draw(with: CGRect(x: margin + indent, y: y, width: w, height: h),
                      options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            y += h + 4
        }

        mutating func image(_ img: UIImage, maxHeight: CGFloat = 520) {
            guard img.size.width > 0 else { return }
            var w = width
            var h = img.size.height * w / img.size.width
            if h > maxHeight { h = maxHeight; w = img.size.width * h / img.size.height }
            ensure(h)
            img.draw(in: CGRect(x: margin, y: y, width: w, height: h))
            y += h + 8
        }

        mutating func divider() {
            ensure(10)
            let p = UIBezierPath()
            p.move(to: CGPoint(x: margin, y: y + 4))
            p.addLine(to: CGPoint(x: page.width - margin, y: y + 4))
            UIColor.lightGray.setStroke()
            p.lineWidth = 0.5
            p.stroke()
            y += 10
        }

        @MainActor
        mutating func blocks(_ bs: [Block], indent: CGFloat = 0) {
            let body = UIFont.systemFont(ofSize: 12)
            for b in bs {
                switch b.type {
                case .h1:
                    gap(6); text(b.text, font: .systemFont(ofSize: 18, weight: .bold), indent: indent)
                case .h2:
                    gap(4); text(b.text, font: .systemFont(ofSize: 15, weight: .semibold), indent: indent)
                case .text, .action:
                    text(b.text, font: body, indent: indent)
                case .bullet:
                    text("•  " + b.text, font: body, indent: indent)
                case .gear:
                    let g = b.gear ?? GearInfo()
                    let mark = g.status == "packed" ? "📦  " : (g.status == "back" ? "☑︎  " : "☐  ")
                    let tag = g.ownership == "own" ? "" : "（\(GearInfo.ownershipName(g.ownership))\(g.lender.isEmpty ? "" : "・" + g.lender)）"
                    text(mark + b.text + tag, font: body, indent: indent)
                case .todo:
                    text((b.checked ? "☑︎  " : "☐  ") + b.text, font: body, color: b.checked ? .gray : .black, indent: indent)
                case .callout:
                    text("💡 " + b.text, font: body, color: .darkGray, indent: indent)
                case .aiSummary:
                    text("✨ " + b.text, font: .systemFont(ofSize: 12, weight: .semibold), color: .darkGray, indent: indent)
                    if !b.body.isEmpty { text(b.body, font: body, color: .darkGray, indent: indent + 14) }
                    for c in b.children { text((c.checked ? "☑︎  " : "☐  ") + c.text, font: body, color: .darkGray, indent: indent + 14) }
                case .toggle:
                    text("▸ " + b.text, font: .systemFont(ofSize: 12, weight: .semibold), indent: indent)
                    text(b.body, font: body, indent: indent + 14)
                case .table:
                    for row in b.rows { text(row.joined(separator: "  |  "), font: body, indent: indent) }
                case .link:
                    text(b.text.isEmpty ? (b.url ?? "") : b.text, font: body, indent: indent)
                    if let u = b.url, !b.text.isEmpty { text(u, font: .systemFont(ofSize: 10), color: .systemBlue, indent: indent) }
                case .divider:
                    divider()
                case .image:
                    if let n = b.photo, let img = PhotoStore.load(n, thumb: false) { image(img) }
                case .icon:
                    let r = ImageRenderer(content: IconView(ref: b.icon, size: 96))
                    r.scale = 2
                    if let img = r.uiImage { image(img, maxHeight: 96) }
                case .cameraPlan:
                    if let p = b.plan, let d = PlanImage.render(p, aspect: 4.0 / 3.0), let img = UIImage(data: d) { image(img) }
                case .storyboard:
                    for (i, f) in (b.frames ?? []).enumerated() {
                        if let d = PlanImage.render(f.plan, aspect: 16.0 / 9.0), let img = UIImage(data: d) { image(img, maxHeight: 260) }
                        let cap = ["分鏡 \(i + 1)", f.shot, f.caption].filter { !$0.isEmpty }.joined(separator: "・")
                        text(cap, font: body, indent: indent)
                    }
                case .subpage:
                    text("📄 " + b.text, font: .systemFont(ofSize: 14, weight: .semibold), indent: indent)
                    blocks(b.children, indent: indent + 14)
                case .noteRef:
                    break
                case .audio:
                    text("🎙 " + b.text + (b.duration.map { "（" + TimeTag.format($0) + "）" } ?? ""), font: body, color: .darkGray, indent: indent)
                case .scene:
                    gap(6); text(b.text.uppercased(), font: .systemFont(ofSize: 12, weight: .bold), indent: indent)
                case .character:
                    text(b.text, font: .systemFont(ofSize: 12, weight: .semibold), indent: indent + 160)
                case .dialogue:
                    text(b.text, font: body, indent: indent + 90)
                case .transition:
                    text(b.text, font: .systemFont(ofSize: 12, weight: .semibold), indent: indent + 300)
                }
            }
        }
    }
}

extension PhotoStore {
    static func fileURL(_ name: String) -> URL? {
        guard let u = directory?.appendingPathComponent(name), FileManager.default.fileExists(atPath: u.path) else { return nil }
        return u
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

/// 系統分享面板（可存到「檔案」、AirDrop、LINE…）。
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
