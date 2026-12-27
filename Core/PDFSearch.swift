import Foundation
#if canImport(PDFKit)
import CoreText
import PDFKit
#endif

enum PDFSearch {
    // Existing digital pages only need a bounded search probe. For scans we
    // have an independent transcript and can check the entire generated layer.
    static func sample(_ text: String?) -> String? {
        guard let text, let start = text.firstIndex(where: { $0.isLetter || $0.isNumber }) else { return nil }
        return String(text[start...].prefix(16).prefix { $0.isLetter || $0.isNumber })
    }

    struct Probe {
        let terms: [String]
        private let expectedLines: [String: Int]

        init?(source: String) {
            guard let word = sample(source) else { return nil }
            terms = [word]
            expectedLines = [:]
        }

        init?(recognized lines: [String]) {
            guard let first = lines.lazy.compactMap({ sample($0) }).first else { return nil }
            var terms = [first]
            // Probe both ends of a long unspaced line, too. PDFKit search
            // must find these words in the persisted page, not just extract text.
            for line in lines.reversed() {
                guard let end = line.lastIndex(where: { $0.isLetter || $0.isNumber }) else { continue }
                let last = String(line[...end].suffix(16).reversed()
                    .prefix { $0.isLetter || $0.isNumber }.reversed())
                if last != first { terms.append(last) }
                break
            }
            self.terms = terms
            var counts: [String: Int] = [:]
            for line in lines {
                let key = Self.key(line)
                if !key.isEmpty { counts[key, default: 0] += 1 }
            }
            expectedLines = counts
        }

        // A PDF may infer different runs of whitespace or use a ligature.
        // Compare each recognized line independently of layout order. Repeated
        // lines must have at least as many occurrences after the final write.
        private static func key(_ text: String) -> String {
            text.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace && $0 != "\u{ad}" }
        }

        func containsLines(in text: String?) -> Bool {
            if expectedLines.isEmpty { return true }
            guard let text else { return false }
            let body = Self.key(text)
            for (line, count) in expectedLines {
                var start = body.startIndex
                for _ in 0..<count {
                    guard let found = body.range(of: line, options: .literal, range: start..<body.endIndex)
                    else { return false }
                    start = found.upperBound
                }
            }
            return true
        }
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
    /// Only retain a text layer when it can be used without bypassing the
    /// visible crop or restoring hidden words.
    static func page(_ source: PDFPage, rotation: Int, position: Int,
                     in folder: URL, progress: Progress) throws -> (PDFPage, Probe?, PDFDocument?) {
        guard try PDFTextVisibility.isUncovered(source) else { throw Failure.covered(position) }
        if try !PDFTextVisibility.mayIndex(source) {
            try PDFProcessor.check(progress)
            // Start a fresh page from the visible pixels. Replaying the
            // original stream would put the old searchable words back.
            guard let ref = source.pageRef, let image = PDFRaster.png.render(ref) else { throw Failure.render(position) }
            let crop = ref.getBoxRect(.cropBox).intersection(ref.getBoxRect(.mediaBox))
            let sideways = Int(ref.rotationAngle) % 180 != 0
            var box = CGRect(origin: .zero, size: sideways ? CGSize(width: crop.height, height: crop.width) : crop.size)
            let url = folder.appendingPathComponent("visible-\(position).pdf")
            guard let pdf = CGContext(url as CFURL, mediaBox: &box, nil) else { throw Failure.write }
            pdf.beginPDFPage(nil)
            pdf.draw(image, in: box)
            pdf.endPDFPage()
            pdf.closePDF()
            try PDFProcessor.check(progress)
            guard let clean = PDFDocument(url: url), let page = clean.page(at: 0) else { throw Failure.write }
            let (result, probe, layer) = try recognize(page, rotation: rotation, position: position,
                                                       in: folder, progress: progress)
            return (result, probe, layer ?? clean)
        }
        return try recognize(source, rotation: rotation, position: position, in: folder, progress: progress)
    }

    private static func recognize(_ source: PDFPage, rotation: Int, position: Int,
                                  in folder: URL, progress: Progress) throws -> (PDFPage, Probe?, PDFDocument?) {
        guard let copy = source.copy() as? PDFPage else { throw Failure.missingPage(position) }
        let angle = (source.rotation + rotation + 360) % 360
        copy.rotation = angle
        if let existing = source.string, let probe = Probe(source: existing) { return (copy, probe, nil) }

        // Use the same Vision transcript as text and Markdown export. Accepting
        // a PDFKit OCR result based on its own first word missed truncated lines.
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
        guard let probe = Probe(recognized: lines.map(\.text)) else {
            // Blank pages keep their position, but do not count as a successful OCR.
            return (copy, nil, nil)
        }
        let output = folder.appendingPathComponent("layer-\(position).pdf")
        let document = try overlay(lines, on: source, rotation: applied, to: output,
                                   position: position, progress: progress)
        guard let page = document.page(at: 0) else { throw Failure.textLayer(position) }
        page.rotation = angle
        return (page, probe, document)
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
        drawLayer(lines, in: context, crop: crop, raster: raster, degrees: degrees, progress: progress)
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

    /// Add only recognized words, never the source PDF's objects. The caller
    /// owns the PDF page, so this also works on an already-opaque bitmap.
    static func drawLayer(_ lines: [PDFPageText.Line], in context: CGContext, crop: CGRect,
                          raster: CGRect, degrees: Int, progress: Progress) {
        context.saveGState()
        defer { context.restoreGState() }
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
    }

    static func verify(_ file: URL, samples: [Probe?], progress: Progress) throws {
        guard let document = PDFDocument(url: file), document.pageCount == samples.count else { throw Failure.write }
        // Start after the previous page. A matching term on some other page
        // must never mask a missing layer, even for duplicates of the same scan.
        var previous: PDFSelection?
        for (index, sample) in samples.enumerated() {
            guard let sample else { continue }
            try PDFProcessor.check(progress)
            guard let page = document.page(at: index), page.numberOfCharacters > 0,
                  sample.containsLines(in: page.string),
                  let selection = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)) else {
                throw Failure.textLayer(index + 1)
            }
            for term in sample.terms {
                try PDFProcessor.check(progress)
                guard let hit = document.findString(term, fromSelection: previous, withOptions: []),
                      let matched = hit.pages.first, document.index(for: matched) == index, hit.string?.isEmpty == false
                else { throw Failure.textLayer(index + 1) }
            }
            previous = selection
        }
    }
    #endif
}
