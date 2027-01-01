#if canImport(PDFKit)
import Foundation
import PDFKit
import Vision

/// The caller must first check the document's copy permission. Rendering is
/// local, at most one page at a time. Never export a hidden OCR layer verbatim.
enum PDFPageText {
    case text(String, recognized: Bool)
    case blank
    case unavailable

    static let notice = "本机文字识别，结果请核对。"

    struct Line {
        let text: String
        /// Vision coordinates are normalized, with the origin at the lower left.
        let bounds: CGRect
        var confidence: Float? = nil
    }

    static func read(_ page: PDFPage, rotation: Int = 0, pageNumber: Int = 1) throws -> Self {
        try Task.checkCancellation()
        guard try PDFTextVisibility.isUncovered(page) else { throw PDFProcessor.Failure.covered(pageNumber) }
        if page.bounds(for: .cropBox) == page.bounds(for: .mediaBox),
           try PDFTextVisibility.useNativeText(page, checkingPaint: true),
           let text = page.string, text.contains(where: { !$0.isWhitespace }) {
            return .text(text, recognized: false)
        }
        guard let ref = page.pageRef, let lines = try recognize(ref, rotation: rotation) else { return .unavailable }
        guard !lines.isEmpty else { return .blank }
        return .text(lines.map(\.text).joined(separator: "\n"), recognized: true)
    }

    /// nil means the recognizer failed. An empty array means it ran but found no words.
    static func recognize(_ ref: CGPDFPage, rotation: Int) throws -> [Line]? {
        try Task.checkCancellation()
        let result: [Line]? = autoreleasepool {
            guard let raster = PDFRaster.recognition.render(ref, rotation: rotation) else { return nil }
            return try? recognize(raster)
        }
        try Task.checkCancellation()
        return result
    }

    static func recognize(_ raster: CGImage) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let supported = try request.supportedRecognitionLanguages()
        let preferred = ["zh-Hans", "en-US", "zh-Hant", "ja-JP"].filter(supported.contains)
        if !preferred.isEmpty { request.recognitionLanguages = preferred }
        try VNImageRequestHandler(cgImage: raster, options: [:]).perform([request])
        let lines = (request.results ?? []).compactMap { result -> Line? in
            guard let candidate = result.topCandidates(1).first else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return Line(text: text, bounds: result.boundingBox, confidence: candidate.confidence)
        }
        return lines.contains { $0.text.rangeOfCharacter(from: .alphanumerics) != nil } ? lines : []
    }
}
#endif
