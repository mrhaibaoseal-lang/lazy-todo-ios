import UIKit
import Vision
import CoreImage

/// 圖示圖片處理：自動去背（iOS 的主體擷取）、裁成正方形。
enum IconRaster {
    /// 把照片方向轉正（相機照片常常帶旋轉資訊）。
    static func upright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let renderer = UIGraphicsImageRenderer(size: image.size)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: image.size)) }
    }

    /// 放進 side×side 的正方形。rounded＝填滿並裁成圓角方形（沒去背時用）；否則完整縮進去、背景透明。
    static func fit(_ image: UIImage, side: CGFloat = 256, rounded: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.image { _ in
            let w = image.size.width, h = image.size.height
            guard w > 0, h > 0 else { return }
            if rounded {
                UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: side, height: side), cornerRadius: side * 0.22).addClip()
                let scale = max(side / w, side / h)
                let dw = w * scale, dh = h * scale
                image.draw(in: CGRect(x: (side - dw) / 2, y: (side - dh) / 2, width: dw, height: dh))
            } else {
                let inner = side * 0.92
                let scale = min(inner / w, inner / h)
                let dw = w * scale, dh = h * scale
                image.draw(in: CGRect(x: (side - dw) / 2, y: (side - dh) / 2, width: dw, height: dh))
            }
        }
    }
}

enum Cutout {
    /// 自動去背：只留下主體。失敗（例如模擬器、找不到主體）回 nil。
    static func apply(_ image: UIImage) async -> UIImage? {
        let base = IconRaster.upright(image)
        guard let cg = base.cgImage else { return nil }
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                let request = VNGenerateForegroundInstanceMaskRequest()
                do {
                    try handler.perform([request])
                    guard let obs = request.results?.first else { cont.resume(returning: nil); return }
                    let buffer = try obs.generateMaskedImage(
                        ofInstances: obs.allInstances, from: handler, croppedToInstancesExtent: true)
                    let ci = CIImage(cvPixelBuffer: buffer)
                    let ctx = CIContext()
                    guard let out = ctx.createCGImage(ci, from: ci.extent) else { cont.resume(returning: nil); return }
                    cont.resume(returning: UIImage(cgImage: out))
                } catch {
                    cont.resume(returning: nil)
                }
            }
        }
    }
}
