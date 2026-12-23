#if canImport(PDFKit)
import Foundation
import PDFKit
import Vision

/// The caller must first check the document's copy permission. Rendering is
/// local, at most one page at a time. Leave embedded text entirely alone.
enum PDFPageText {
    case text(String, recognized: Bool)
    case blank
    case unavailable

    static let notice = "本机文字识别，结果请核对。"

    static func read(_ page: PDFPage, rotation: Int = 0) throws -> Self {
        try Task.checkCancellation()
        if let text = page.string, text.contains(where: { !$0.isWhitespace }) {
            return .text(text, recognized: false)
        }
        let result: Self = autoreleasepool {
            guard let raster = render(page, rotation: rotation) else { return .unavailable }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            do {
                let supported = try request.supportedRecognitionLanguages()
                let preferred = ["zh-Hans", "en-US", "zh-Hant", "ja-JP"].filter(supported.contains)
                if !preferred.isEmpty { request.recognitionLanguages = preferred }
                try VNImageRequestHandler(cgImage: raster, options: [:]).perform([request])
                let lines = (request.results ?? []).compactMap { result in
                    result.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines)
                }.filter { !$0.isEmpty }
                guard lines.contains(where: { $0.rangeOfCharacter(from: .alphanumerics) != nil }) else {
                    return .blank
                }
                return .text(lines.joined(separator: "\n"), recognized: true)
            } catch {
                return .unavailable
            }
        }
        try Task.checkCancellation()
        return result
    }

    private static func render(_ page: PDFPage, rotation: Int) -> CGImage? {
        guard let ref = page.pageRef else { return nil }
        let crop = ref.getBoxRect(.cropBox).intersection(ref.getBoxRect(.mediaBox))
        guard !crop.isNull, !crop.isEmpty, !crop.isInfinite,
              crop.width.isFinite, crop.height.isFinite,
              crop.origin.x.isFinite, crop.origin.y.isFinite else { return nil }
        let edge = max(crop.width, crop.height)
        let scale = min(4, 2048 / edge)
        let rotated = (Int(ref.rotationAngle) + rotation % 360) % 180 != 0
        let w = Int(min(2048, ceil((rotated ? crop.height : crop.width) * scale)))
        let h = Int(min(2048, ceil((rotated ? crop.width : crop.height) * scale)))
        guard w > 0, h > 0, let context = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let target = CGRect(x: 0, y: 0, width: w, height: h)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(target)
        context.concatenate(ref.getDrawingTransform(.cropBox, rect: target,
                                                     rotate: Int32(rotation % 360), preserveAspectRatio: true))
        context.clip(to: crop)
        context.drawPDFPage(ref)
        return context.makeImage()
    }
}
#endif
