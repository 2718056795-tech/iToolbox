import Foundation
#if canImport(PDFKit)
import CoreText
import PDFKit
#endif

enum PDFSearch {
    // Keep just one bounded search term per page for the final, on-disk check.
    static func sample(_ text: String?) -> String? {
        guard let text, let start = text.firstIndex(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return String(text[start...].prefix(16).prefix { $0.isLetter || $0.isNumber })
    }

    /// Invert PDFRaster's uniform scale and centering, including sub-pixel padding.
    /// The caller translates to the crop center and undoes the clockwise rotation.
    static func lineBox(_ bounds: CGRect, crop: CGRect, raster: CGRect, degrees: Int) -> CGRect? {
        let box = bounds.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !box.isNull, !box.isEmpty, !crop.isEmpty, !raster.isEmpty else { return nil }
        let swapped = degrees % 180 != 0
        let scale = min(raster.width / (swapped ? crop.height : crop.width),
                        raster.height / (swapped ? crop.width : crop.height))
        guard scale.isFinite, scale > 0 else { return nil }
        return CGRect(x: (box.minX - 0.5) * raster.width / scale, y: (box.minY - 0.5) * raster.height / scale,
                      width: box.width * raster.width / scale, height: box.height * raster.height / scale)
    }

    #if canImport(PDFKit)
    typealias Failure = PDFProcessor.Failure

    // Prefer a Unicode face for stable PDF text extraction. Keep the font
    // choice per process instead of enumerating installed fonts on every page.
    private static let overlayFont: CTFont = {
        let names = ["ArialUnicodeMS", "HiraginoSansGB-W3", "STHeitiSC-Light", "PingFangSC-Regular"]
        for name in names {
            let face = CTFontCreateWithName(name as CFString, 32, nil)
            if CTFontCopyPostScriptName(face) as String == name { return face }
        }
        return CTFontCreateWithName("Helvetica" as CFString, 32, nil)
    }()

    /// Sources have passed PDFProcessor's edit and copy permission checks.
    /// Run OCR on one page at a time, never on the already searchable pages.
    static func page(_ source: PDFPage, rotation: Int, position: Int,
                     in folder: URL, progress: Progress) throws -> (PDFPage, String?, PDFDocument?) {
        guard let copy = source.copy() as? PDFPage else { throw Failure.missingPage(position) }
        let angle = (source.rotation + rotation + 360) % 360
        copy.rotation = angle
        if let word = sample(source.string) { return (copy, word, nil) }

        // The native writer preserves the original PDF operators and annotations.
        // Some systems finish writing but add no text, especially for tiled scans.
        let file = folder.appendingPathComponent("ocr-\(position).pdf")
        let single = PDFDocument()
        single.insert(copy, at: 0)
        let written = single.write(to: file, withOptions: [.saveTextFromOCROption: true])
        try PDFProcessor.check(progress)
        if written, let document = PDFDocument(url: file), let recognized = document.page(at: 0),
           recognized.rotation == angle, let word = sample(recognized.string),
           document.findString(word, fromSelection: nil, withOptions: []) != nil {
            return (recognized, word, document)
        }
        try? FileManager.default.removeItem(at: file)

        guard let ref = source.pageRef else { throw Failure.render(position) }
        // Respect user corrections. If a user rotated a readable scan sideways,
        // try the original orientation before treating it as a blank page.
        var applied = rotation
        var lines = try PDFPageText.recognize(ref, rotation: applied)
        try PDFProcessor.check(progress)
        if lines?.isEmpty == true, rotation != 0 {
            applied = 0
            lines = try PDFPageText.recognize(ref, rotation: applied)
            try PDFProcessor.check(progress)
        }
        guard let lines else { throw Failure.recognition }
        guard let word = lines.lazy.compactMap({ sample($0.text) }).first else {
            // Blank pages keep their position, but do not count as a successful OCR.
            guard let blank = source.copy() as? PDFPage else { throw Failure.missingPage(position) }
            blank.rotation = angle
            return (blank, nil, nil)
        }
        let output = folder.appendingPathComponent("layer-\(position).pdf")
        let document = try overlay(lines, on: source, rotation: applied, to: output,
                                   position: position, progress: progress)
        guard let page = document.page(at: 0) else { throw Failure.textLayer(position) }
        page.rotation = angle
        return (page, word, document)
    }

    /// Draw the original PDF graphics, not the downsampled image used by Vision.
    /// Store text in PDF rendering mode 3 (invisible) at the recognized locations.
    static func overlay(_ lines: [PDFPageText.Line], on source: PDFPage, rotation: Int, to file: URL,
                        position: Int, progress: Progress) throws -> PDFDocument {
        guard let ref = source.pageRef else { throw Failure.render(position) }
        var media = ref.getBoxRect(.mediaBox)
        let original = Int(ref.rotationAngle)
        guard let (crop, raster) = PDFRaster.recognition.layout(mediaBox: media, cropBox: ref.getBoxRect(.cropBox),
                                                                 sourceRotation: original, rotation: rotation),
              let context = CGContext(file as CFURL, mediaBox: &media, nil) else { throw Failure.render(position) }
        let degrees = (original + rotation) % 360
        context.beginPDFPage(nil)
        context.saveGState()
        context.drawPDFPage(ref)
        context.restoreGState()
        context.clip(to: crop)
        context.translateBy(x: crop.midX, y: crop.midY)
        context.rotate(by: CGFloat(degrees) * .pi / 180)
        // Some fallback CJK fonts map unified characters to lookalike
        // radicals on PDF extraction. Prefer a Unicode face and tag the
        // original string so copy and search retain its actual characters.
        let font = overlayFont
        for line in lines {
            if progress.isCancelled || Task.isCancelled { break }
            guard let box = lineBox(line.bounds, crop: crop, raster: raster, degrees: degrees) else { continue }
            // Core Text provides fallback fonts for Chinese and other scripts.
            let text = NSAttributedString(string: line.text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font
            ])
            let run = CTLineCreateWithAttributedString(text as CFAttributedString)
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(run, &ascent, &descent, nil))
            guard width > 0, ascent + descent > 0 else { continue }
            context.saveGState()
            context.translateBy(x: box.minX, y: box.minY)
            context.scaleBy(x: box.width / width, y: box.height / (ascent + descent))
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: 0, y: descent)
            context.setTextDrawingMode(.invisible)
            CGPDFContextBeginTag(context, .span, [CGPDFTagProperty.actualText: line.text] as CFDictionary)
            CTLineDraw(run, context)
            CGPDFContextEndTag(context)
            context.restoreGState()
        }
        context.endPDFPage()
        context.closePDF()
        try PDFProcessor.check(progress)
        guard let document = PDFDocument(url: file), let page = document.page(at: 0) else {
            throw Failure.textLayer(position)
        }
        for box in [PDFDisplayBox.cropBox, .bleedBox, .trimBox, .artBox] {
            page.setBounds(source.bounds(for: box), for: box)
        }
        for annotation in source.annotations {
            guard let copy = annotation.copy() as? PDFAnnotation else { throw Failure.write }
            page.addAnnotation(copy)
        }
        return document
    }

    static func verify(_ file: URL, samples: [String?], progress: Progress) throws {
        guard let document = PDFDocument(url: file), document.pageCount == samples.count else { throw Failure.write }
        // Start after the previous page. A matching term on some other page
        // must never mask a missing layer, even for duplicates of the same scan.
        var previous: PDFSelection?
        for (index, sample) in samples.enumerated() {
            guard let sample else { continue }
            try PDFProcessor.check(progress)
            guard let page = document.page(at: index), page.numberOfCharacters > 0,
                  let hit = document.findString(sample, fromSelection: previous, withOptions: []),
                  let matched = hit.pages.first, document.index(for: matched) == index, hit.string?.isEmpty == false,
                  let selection = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)) else {
                throw Failure.textLayer(index + 1)
            }
            previous = selection
        }
    }
    #endif
}
