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
            guard let ref = page.pageRef,
                  let raster = PDFRaster.recognition.render(ref, rotation: rotation) else { return .unavailable }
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
}
#endif
