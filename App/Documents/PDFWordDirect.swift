import PDFKit
import UIKit

/// High-compatibility direct PDF-to-Word extraction and artwork separation.
/// Designed for real-world CJK and multilingual statements, receipts and
/// browser-exported PDFs where strict pixel-proof gates would otherwise drop
/// an entire page to a flat image. Still filters invisible `3 Tr` / zero-alpha
/// OCR layers and preserves logos, icons, dividers and vector rules.
enum PDFWordDirect {
    enum PageOutcome {
        case editable(WordPage)
        case imageOnly(WordPage, reason: FallbackReason)
    }

    enum FallbackReason: Hashable {
        case noTextLayer
        case invisibleTextOnly
        case noVisibleInk
    }

    static func convertPage(_ page: PDFPage, points: CGSize) throws -> PageOutcome {
        try Task.checkCancellation()
        guard let ref = page.pageRef else { throw PDFProcessor.Failure.invalid }

        func imageOnly(_ reason: FallbackReason) throws -> PageOutcome {
            guard let raster = PDFRaster.png.render(ref, transparent: false) else {
                throw PDFProcessor.Failure.invalid
            }
            let graphic = WordGraphic(png: try PDFWordImages.png(raster), rect: CGRect(origin: .zero, size: points))
            return .imageOnly(WordPage(points: points, lines: [], graphics: [graphic]), reason: reason)
        }

        guard page.numberOfCharacters > 0, let rawText = page.string,
              !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return try imageOnly(.noTextLayer)
        }

        if try hasOnlyInvisibleText(page) {
            return try imageOnly(.invisibleTextOnly)
        }

        let lines = try extractLines(page, points: points)
        guard !lines.isEmpty else {
            return try imageOnly(.noTextLayer)
        }

        guard let artwork = PDFRaster.png.render(ref, transparent: true) else {
            throw PDFProcessor.Failure.invalid
        }
        let shapes = (try? PDFWordVectors.extract(page, points: points)) ?? []
        let composed = try compose(artwork, points: points, lines: lines, shapes: shapes)
        if composed.lines.isEmpty {
            return .imageOnly(composed, reason: .noVisibleInk)
        }
        return .editable(composed)
    }

    /// Lightweight operator scan that detects pages whose only text uses
    /// invisible rendering mode (`3 Tr`) or near-zero opacity (`ca < 0.05`),
    /// such as scanned PDFs with a hidden OCR layer. Never rejects ordinary
    /// clips, rounded cards, faux-bold strokes or Form XObjects.
    static func hasOnlyInvisibleText(_ page: PDFPage) throws -> Bool {
        try Task.checkCancellation()
        guard let ref = page.pageRef, let table = CGPDFOperatorTableCreate() else { return false }
        defer { CGPDFOperatorTableRelease(table) }
        let scannerState = VisibilityScan(table: table)
        let content = CGPDFContentStreamCreateWithPage(ref)
        defer { CGPDFContentStreamRelease(content) }
        scannerState.inspect(content)
        try Task.checkCancellation()
        return scannerState.invisibleShows > 0 && scannerState.visibleShows == 0
    }

    /// Resilient per-character line extractor. Skips unreadable or unmeasurable
    /// individual glyphs rather than discarding the entire page.
    static func extractLines(_ page: PDFPage, points: CGSize) throws -> [WordLine] {
        try Task.checkCancellation()
        let count = page.numberOfCharacters
        guard (1...64_000).contains(count), let text = page.string, text.utf16.count == count,
              let layout = Layout(page, points: points) else { return [] }

        let styled = page.attributedString
        let styles = styled.flatMap { value -> NSAttributedString? in
            value.length == count && value.string.utf16.elementsEqual(text.utf16) ? value : nil
        }

        let detected = WordGlyphBox.indexing(text, rotated: layout.rotation % 180 != 0, fontSize: { index in
            guard let styles, index >= 0, index < styles.length else { return nil }
            return Style(styles.attributes(at: index, effectiveRange: nil)).size
        }) {
            page.characterBounds(at: $0)
        }
        let indexing: WordGlyphBox.Indexing
        if detected == .ambiguous {
            indexing = resolveIndexing(text, page: page)
        } else {
            indexing = detected
        }

        var lines = [WordLine]()
        var run = ""
        var spaces = ""
        var bounds = CGRect.null
        var previous = CGRect.null
        var style = Style()
        var effective = NSRange(location: 0, length: 0)
        var offset = 0
        var glyphOffset = 0
        var recentGlyphs = [(character: Character, rect: CGRect)]()
        recentGlyphs.reserveCapacity(64)

        func finish() {
            let trimmed = run.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty, !bounds.isNull, !bounds.isEmpty,
               let clamped = layout.clamp(bounds) {
                let rawSize = style.size ?? max(6, min(72, clamped.height * 0.85))
                let fontSize = max(4, min(200, rawSize))
                lines.append(WordLine(text: trimmed, rect: clamped, fontSize: fontSize,
                                      bold: style.bold, italic: style.italic, color: style.color))
            }
            run = ""
            spaces = ""
            bounds = .null
            previous = .null
        }

        for character in text {
            if offset % 256 == 0 { try Task.checkCancellation() }
            let length = character.utf16.count
            defer {
                offset += length
                if indexing == .indexed || !character.isNewline { glyphOffset += length }
            }
            if character.isWhitespace {
                if character.isNewline || character == "\t" || spaces.count >= 2 {
                    finish()
                } else if !run.isEmpty {
                    spaces.append(character)
                }
                continue
            }
            guard length <= 64, character.unicodeScalars.allSatisfy(readable) else {
                finish()
                continue
            }
            if let styles, offset >= NSMaxRange(effective) {
                let next = Style(styles.attributes(at: offset, effectiveRange: &effective))
                if run.isEmpty {
                    style = next
                } else if !style.compatible(with: next) {
                    if WordAmount.continues(run, character) {
                        // Keep amount punctuation with its digits' style.
                    } else {
                        finish()
                        style = next
                    }
                }
            }

            let fontSize = style.size ?? 12
            let measured = layout.bounds(page, range: glyphOffset..<(glyphOffset + length))
            let box: CGRect
            if let measured, measured.width > 0, measured.height > 0,
               measured.width <= max(fontSize * 6, points.width * 0.6),
               measured.height <= max(fontSize * 4, 120) {
                box = measured
            } else if !previous.isNull, spaces.isEmpty {
                box = layout.clamp(WordGlyphBox.following(previous, fontSize: fontSize)) ?? previous
            } else {
                continue
            }

            // Skip overlapping duplicate glyphs from double-struck faux-bold streams,
            // regardless of whether PDFKit emits them consecutively, interleaved or split.
            let dupX = max(1.0, fontSize * 0.12)
            let dupY = max(1.0, fontSize * 0.15)
            if recentGlyphs.contains(where: { prior in
                prior.character == character
                    && abs(box.minX - prior.rect.minX) <= dupX
                    && abs(box.midY - prior.rect.midY) <= dupY
            }) {
                spaces = ""
                continue
            }
            if recentGlyphs.count >= 64 { recentGlyphs.removeFirst() }
            recentGlyphs.append((character, box))

            var insertSpaces = spaces
            if !previous.isNull {
                let rowHeight = max(min(previous.height, box.height), fontSize * 0.75)
                let newRow = abs(box.midY - bounds.midY) > rowHeight * 0.55
                let forwardGap = box.minX - previous.maxX
                let backwardJump = box.minX < previous.minX - max(fontSize * 0.5, 4)
                let columnThreshold = max(rowHeight * 0.85, fontSize * 0.9, 5)
                if newRow || backwardJump || forwardGap > columnThreshold {
                    finish()
                    insertSpaces = ""
                } else if !insertSpaces.isEmpty, forwardGap < fontSize * 0.08 {
                    // Suppress synthetic spaces inserted by PDFKit between touching glyphs.
                    insertSpaces = ""
                }
            }
            if lines.count >= 2_048 { break }
            run += insertSpaces
            spaces = ""
            run.append(character)
            bounds = bounds.union(box)
            previous = box
        }
        finish()
        try Task.checkCancellation()
        return ordered(lines)
    }

    /// Separate editable text from page artwork using tolerant per-line contrast
    /// and ink-selective erasure so thin CJK strokes, light weights, rounded
    /// cards, logos and dividers all survive cleanly.
    static func compose(_ image: CGImage, points: CGSize, lines: [WordLine],
                        shapes: [WordShape] = []) throws -> WordPage {
        try Task.checkCancellation()
        let width = image.width, height = image.height
        guard points.width.isFinite, points.height.isFinite, points.width > 0, points.height > 0,
              (1...4096).contains(width), (1...4096).contains(height),
              width * height <= 8_000_000 else { throw PDFProcessor.Failure.invalid }

        func original() throws -> WordPage {
            let graphic = WordGraphic(png: try PDFWordImages.png(image), rect: CGRect(origin: .zero, size: points))
            return WordPage(points: points, lines: [], graphics: [graphic])
        }
        guard !lines.isEmpty else { return try original() }

        let bitmap = try Bitmap(image, points: points)
        var edits = [(Box, Pixel, Pixel)]()
        var editable = [WordLine]()
        for line in lines {
            try Task.checkCancellation()
            var sample = line.rect
            if sample.height < line.fontSize * 0.45, line.fontSize > 0 {
                let extra = line.fontSize - sample.height
                sample = CGRect(x: sample.minX, y: max(0, sample.minY - extra),
                                width: sample.width, height: min(points.height - max(0, sample.minY - extra), line.fontSize))
            }
            guard let box = bitmap.box(sample),
                  let (paper, ink) = bitmap.sampleColors(in: box) else { continue }
            let pdfColor = Pixel.fromRGB(line.color)
            let chosenColor = pdfColor.distance(to: paper) >= 24 ? line.color : ink.packedRGB
            edits.append((box, paper, ink))
            editable.append(WordLine(text: line.text, rect: line.rect, fontSize: line.fontSize,
                                     bold: line.bold, italic: line.italic, color: chosenColor))
        }
        guard !editable.isEmpty else { return try original() }

        for (box, paper, ink) in edits {
            try Task.checkCancellation()
            try bitmap.eraseText(in: box, paper: paper, ink: ink)
        }

        var vectors = [WordShape]()
        for shape in shapes {
            try Task.checkCancellation()
            if bitmap.removeVerifiedShape(shape) { vectors.append(shape) }
        }
        return WordPage(points: points, lines: editable, graphics: try bitmap.graphics(from: image), shapes: vectors)
    }

    // MARK: - Helpers

    private static func resolveIndexing(_ text: String, page: PDFPage) -> WordGlyphBox.Indexing {
        var indexed = 0
        var compact = 0
        var indexedLast = -1
        var compactLast = -1
        for character in text {
            let length = character.utf16.count
            if !character.isWhitespace {
                indexedLast = indexed
                compactLast = compact
            }
            indexed += length
            if !character.isNewline { compact += length }
        }
        guard indexedLast >= 0, compactLast >= 0, indexedLast != compactLast else { return .indexed }
        func valid(_ rect: CGRect) -> Bool {
            !rect.isNull && !rect.isEmpty && !rect.isInfinite && rect.midX.isFinite && rect.midY.isFinite
        }
        if !valid(page.characterBounds(at: indexedLast)), valid(page.characterBounds(at: compactLast)) {
            return .compact
        }
        return .indexed
    }

    private static func readable(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .privateUse, .unassigned: return false
        default: return scalar.value != 0xfffd && scalar.value != 0xfffc
        }
    }

    private static func ordered(_ lines: [WordLine]) -> [WordLine] {
        var result = lines.sorted { $0.rect.midY < $1.rect.midY }
        var first = 0
        while first < result.count {
            let anchor = result[first]
            var end = first + 1
            while end < result.count {
                guard anchor.sharesBand(with: result[end]) else { break }
                end += 1
            }
            result[first..<end].sort { $0.rect.minX < $1.rect.minX }
            first = end
        }
        // Remove duplicate overlapping runs (e.g. faux-bold double-printed text streams).
        var deduped = [WordLine]()
        deduped.reserveCapacity(result.count)
        for line in result {
            let duplicate = deduped.suffix(8).contains { prior in
                guard prior.text == line.text else { return false }
                let inter = prior.rect.intersection(line.rect)
                guard !inter.isNull, !inter.isEmpty else { return false }
                let minArea = min(prior.rect.width * prior.rect.height, line.rect.width * line.rect.height)
                return minArea > 0 && inter.width * inter.height >= minArea * 0.6
            }
            if !duplicate { deduped.append(line) }
        }
        // Coalesce adjacent touching same-style fragments on the same visual row
        // (e.g. when PDFKit inserts synthetic line breaks between BT/ET chunks).
        var merged = [WordLine]()
        merged.reserveCapacity(deduped.count)
        for line in deduped {
            if let prior = merged.last,
               prior.sharesBand(with: line),
               prior.bold == line.bold, prior.italic == line.italic,
               prior.color == line.color, abs(prior.fontSize - line.fontSize) <= 1.2 {
                let unit = min(prior.fontSize, line.fontSize)
                let gap = line.rect.minX - prior.rect.maxX
                if gap >= -min(prior.rect.width, line.rect.width) * 0.25, gap <= unit * 0.14 {
                    merged[merged.count - 1] = WordLine(
                        text: prior.text + line.text,
                        rect: prior.rect.union(line.rect),
                        fontSize: max(prior.fontSize, line.fontSize),
                        bold: prior.bold,
                        italic: prior.italic,
                        color: prior.color
                    )
                    continue
                }
            }
            merged.append(line)
        }
        return merged
    }

    private struct Style {
        let size: CGFloat?
        let bold: Bool
        let italic: Bool
        let color: UInt32

        init(_ attributes: [NSAttributedString.Key: Any] = [:]) {
            let font = attributes[.font] as? UIFont
            let points = font?.pointSize ?? 0
            size = points > 0 && points < 30_000 ? points : nil
            let traits = font?.fontDescriptor.symbolicTraits ?? []
            let name = font?.fontName ?? ""
            bold = traits.contains(.traitBold)
                || name.localizedCaseInsensitiveContains("Bold")
                || name.localizedCaseInsensitiveContains("Semibold")
                || name.localizedCaseInsensitiveContains("Heavy")
                || name.localizedCaseInsensitiveContains("wght226")
            italic = traits.contains(.traitItalic)
                || name.localizedCaseInsensitiveContains("Italic")
                || name.localizedCaseInsensitiveContains("Oblique")
            color = Self.rgb(attributes[.foregroundColor] as? UIColor)
        }

        func compatible(with other: Style) -> Bool {
            guard bold == other.bold, italic == other.italic, color == other.color else { return false }
            if let a = size, let b = other.size { return abs(a - b) <= 1.2 }
            return true
        }

        private static func rgb(_ color: UIColor?) -> UInt32 {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard let color else { return 0 }
            if !color.getRed(&r, green: &g, blue: &b, alpha: &a) {
                var white: CGFloat = 0
                guard color.getWhite(&white, alpha: &a) else { return 0 }
                r = white; g = white; b = white
            }
            func byte(_ value: CGFloat) -> UInt32 {
                guard value.isFinite else { return 0 }
                return UInt32((min(1, max(0, value)) * 255).rounded())
            }
            return byte(r) << 16 | byte(g) << 8 | byte(b)
        }
    }

    private struct Layout {
        let crop: CGRect
        let rotation: Int
        let points: CGSize
        let sx: CGFloat
        let sy: CGFloat

        init?(_ page: PDFPage, points: CGSize) {
            let angle = (page.rotation % 360 + 360) % 360
            guard angle % 90 == 0, let ref = page.pageRef,
                  min(points.width, points.height) > 0, max(points.width, points.height) < 30_000 else { return nil }
            let media = ref.getBoxRect(.mediaBox)
            let cropBox = ref.getBoxRect(.cropBox)
            let visible = cropBox.isEmpty ? media : cropBox.intersection(media)
            guard !visible.isEmpty, visible.width > 0, visible.height > 0 else { return nil }
            crop = visible
            rotation = angle
            self.points = points
            let view = angle % 180 == 0 ? visible.size : CGSize(width: visible.height, height: visible.width)
            sx = points.width / view.width
            sy = points.height / view.height
            guard sx.isFinite, sy.isFinite, sx > 0, sy > 0 else { return nil }
        }

        func bounds(_ page: PDFPage, range: Range<Int>) -> CGRect? {
            var rect = CGRect.null
            for index in range {
                let box = page.characterBounds(at: index)
                if box.isNull || box.isEmpty { continue }
                guard !box.isInfinite, box.minX.isFinite, box.minY.isFinite,
                      box.maxX.isFinite, box.maxY.isFinite else { continue }
                rect = rect.union(box.standardized)
            }
            guard !rect.isNull, rect.intersects(crop.insetBy(dx: -2, dy: -2)) else { return nil }
            let box = rect.intersection(crop)
            guard !box.isEmpty else { return nil }
            let raw: CGRect
            switch rotation {
            case 0:
                raw = CGRect(x: box.minX - crop.minX, y: crop.maxY - box.maxY,
                             width: box.width, height: box.height)
            case 90:
                raw = CGRect(x: box.minY - crop.minY, y: box.minX - crop.minX,
                             width: box.height, height: box.width)
            case 180:
                raw = CGRect(x: crop.maxX - box.maxX, y: box.minY - crop.minY,
                             width: box.width, height: box.height)
            default:
                raw = CGRect(x: crop.maxY - box.maxY, y: crop.maxX - box.maxX,
                             width: box.height, height: box.width)
            }
            return clamp(CGRect(x: raw.minX * sx, y: raw.minY * sy, width: raw.width * sx, height: raw.height * sy))
        }

        func clamp(_ rect: CGRect) -> CGRect? {
            let pageRect = CGRect(origin: .zero, size: points)
            let clipped = rect.standardized.intersection(pageRect)
            guard !clipped.isNull, !clipped.isEmpty, clipped.width >= 0.25, clipped.height >= 0.25 else { return nil }
            return clipped
        }
    }

    // MARK: - Lightweight Invisible Text Scanner

    private final class VisibilityScan {
        let table: CGPDFOperatorTableRef
        var visibleShows = 0
        var invisibleShows = 0
        private var tr = 0
        private var alpha: CGFloat = 1
        private var stack = [(Int, CGFloat)]()
        private var depth = 0
        private var remaining = 128

        init(table: CGPDFOperatorTableRef) {
            self.table = table
            CGPDFOperatorTableSetCallback(table, "q") { _, p in
                guard let s = VisibilityScan.get(p), s.stack.count < 256 else { return }
                s.stack.append((s.tr, s.alpha))
            }
            CGPDFOperatorTableSetCallback(table, "Q") { _, p in
                guard let s = VisibilityScan.get(p), let prev = s.stack.popLast() else { return }
                (s.tr, s.alpha) = prev
            }
            CGPDFOperatorTableSetCallback(table, "Tr") { scanner, p in
                guard let s = VisibilityScan.get(p) else { return }
                var mode: CGPDFInteger = 0
                if CGPDFScannerPopInteger(scanner, &mode) { s.tr = Int(mode) }
            }
            CGPDFOperatorTableSetCallback(table, "gs") { scanner, p in
                guard let s = VisibilityScan.get(p) else { return }
                var name: UnsafePointer<CChar>?
                var dict: CGPDFDictionaryRef?
                guard CGPDFScannerPopName(scanner, &name), let name,
                      let obj = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), "ExtGState", name),
                      CGPDFObjectGetValue(obj, .dictionary, &dict), let dict else { return }
                var opacity: CGPDFReal = 1
                if CGPDFDictionaryGetNumber(dict, "ca", &opacity), opacity.isFinite {
                    s.alpha = CGFloat(opacity)
                }
            }
            for op in ["Tj", "TJ", "'", "\""] {
                CGPDFOperatorTableSetCallback(table, op) { _, p in
                    guard let s = VisibilityScan.get(p) else { return }
                    if s.tr == 3 || s.alpha < 0.05 { s.invisibleShows += 1 }
                    else { s.visibleShows += 1 }
                }
            }
            CGPDFOperatorTableSetCallback(table, "Do") { scanner, p in
                guard let s = VisibilityScan.get(p), s.depth < 8, s.remaining > 0 else { return }
                var name: UnsafePointer<CChar>?
                var stream: CGPDFStreamRef?
                var subtype: UnsafePointer<CChar>?
                guard CGPDFScannerPopName(scanner, &name), let name,
                      let obj = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), "XObject", name),
                      CGPDFObjectGetValue(obj, .stream, &stream), let stream,
                      let dict = CGPDFStreamGetDictionary(stream),
                      CGPDFDictionaryGetName(dict, "Subtype", &subtype), let subtype,
                      String(cString: subtype) == "Form" else { return }
                var resources: CGPDFDictionaryRef?
                let hasRes = CGPDFDictionaryGetDictionary(dict, "Resources", &resources)
                let saved = (s.tr, s.alpha, s.stack)
                s.stack = []
                defer { (s.tr, s.alpha, s.stack) = saved }
                let child = CGPDFContentStreamCreateWithStream(stream, hasRes ? (resources ?? dict) : dict,
                                                               CGPDFScannerGetContentStream(scanner))
                defer { CGPDFContentStreamRelease(child) }
                s.inspect(child)
            }
        }

        static func get(_ pointer: UnsafeMutableRawPointer?) -> VisibilityScan? {
            pointer.map { Unmanaged<VisibilityScan>.fromOpaque($0).takeUnretainedValue() }
        }

        func inspect(_ content: CGPDFContentStreamRef) {
            guard !Task.isCancelled, depth < 8, remaining > 0 else { return }
            depth += 1
            remaining -= 1
            let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(self).toOpaque())
            defer {
                CGPDFScannerRelease(scanner)
                depth -= 1
            }
            _ = CGPDFScannerScan(scanner)
        }
    }

    // MARK: - Bitmap Separation

    private struct Box {
        let x: Range<Int>
        let y: Range<Int>
        var rect: CGRect { CGRect(x: x.lowerBound, y: y.lowerBound, width: x.count, height: y.count) }
    }

    private typealias Pixel = SIMD4<UInt8>

    private struct Bitmap {
        let context: CGContext
        let pixels: UnsafeMutableBufferPointer<Pixel>
        let width: Int
        let height: Int
        let sx: CGFloat
        let sy: CGFloat

        init(_ image: CGImage, points: CGSize) throws {
            width = image.width
            height = image.height
            sx = CGFloat(width) / points.width
            sy = CGFloat(height) / points.height
            let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            guard sx.isFinite, sy.isFinite,
                  let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: format),
                  let data = context.data else { throw PDFProcessor.Failure.write }
            self.context = context
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            pixels = UnsafeMutableBufferPointer(start: data.bindMemory(to: Pixel.self, capacity: width * height),
                                                count: width * height)
        }

        func box(_ rect: CGRect) -> Box? {
            guard !rect.isEmpty else { return nil }
            let left = max(0, min(width - 1, Int(floor(rect.minX * sx))))
            let top = max(0, min(height - 1, Int(floor(rect.minY * sy))))
            let right = max(left + 1, min(width, Int(ceil(rect.maxX * sx))))
            let bottom = max(top + 1, min(height, Int(ceil(rect.maxY * sy))))
            guard left < right, top < bottom else { return nil }
            return Box(x: left..<right, y: top..<bottom)
        }

        func sampleColors(in box: Box) -> (paper: Pixel, ink: Pixel)? {
            var samples = [Pixel]()
            var rim = [Pixel]()
            let dx = max(1, (box.x.count + 127) / 128)
            let dy = max(1, (box.y.count + 47) / 48)
            let xs = stride(from: box.x.lowerBound, to: box.x.upperBound, by: dx)
            let ys = stride(from: box.y.lowerBound, to: box.y.upperBound, by: dy)
            for y in ys {
                for x in xs { samples.append(pixels[y * width + x]) }
                for x in [box.x.lowerBound - 1, box.x.upperBound] where (0..<width).contains(x) {
                    rim.append(pixels[y * width + x])
                }
            }
            for y in [box.y.lowerBound - 1, box.y.upperBound] where (0..<height).contains(y) {
                for x in xs { rim.append(pixels[y * width + x]) }
            }
            let outside = mode(rim, minimum: max(1, (rim.count + 1) / 2))
            let background = outside.flatMap { color in
                samples.contains(where: { $0.distance(to: color) <= 12 }) ? color : nil
            }
            guard let paper = background ?? mode(samples, minimum: 1) else { return nil }

            var histogram = [Int](repeating: 0, count: 256)
            var colors = [Pixel](repeating: paper, count: 256)
            var marks = 0
            for pixel in samples {
                let delta = pixel.distance(to: paper)
                if delta <= 10 { continue }
                marks += 1
                histogram[delta] += 1
                colors[delta] = pixel
            }
            guard marks >= 2 else { return nil }
            var contrast = 255, tail = marks / 20
            while contrast > 0, tail >= histogram[contrast] {
                tail -= histogram[contrast]
                contrast -= 1
            }
            guard contrast >= 18 else { return nil }
            return (paper, colors[contrast])
        }

        private func mode(_ values: [Pixel], minimum: Int) -> Pixel? {
            var counts = [Pixel: Int]()
            var best = minimum - 1
            var result: Pixel?
            for pixel in values {
                let count = counts[pixel, default: 0] + 1
                counts[pixel] = count
                if count > best {
                    best = count
                    result = pixel
                }
            }
            return result
        }

        /// Ink-selective erasure: removes text pixels and their antialiasing
        /// fringe while keeping continuous table rules and unrelated colored
        /// artwork (e.g. a logo or divider grazed by a tall CJK ascent box).
        func eraseText(in box: Box, paper: Pixel, ink: Pixel) throws {
            let contrast = max(1, ink.distance(to: paper))
            let pad = min(2, max(1, box.y.count / 12))
            func shouldErase(_ pixel: Pixel) -> Bool {
                let delta = pixel.distance(to: paper)
                if delta <= 4 { return false }
                if pixel.distance(to: ink) <= 44 { return true }
                return pixel.isBlend(paper, ink, fraction: delta, scale: contrast, tolerance: 36)
            }
            func extent(_ range: Range<Int>, across: Range<Int>, limit: Int,
                        step: Int, crossStep: Int) -> Range<Int> {
                func continues(_ i: Int) -> Bool {
                    var marked = 0
                    for j in across where shouldErase(pixels[i * step + j * crossStep]) { marked += 1 }
                    return marked > 0 && marked * 10 < across.count * 9
                }
                var lo = range.lowerBound, hi = range.upperBound
                while lo > max(0, range.lowerBound - pad), continues(lo), continues(lo - 1) { lo -= 1 }
                while hi < min(limit, range.upperBound + pad), continues(hi - 1), continues(hi) { hi += 1 }
                return lo..<hi
            }
            let xs = extent(box.x, across: box.y, limit: width, step: 1, crossStep: width)
            let ys = extent(box.y, across: box.x, limit: height, step: width, crossStep: 1)

            func rule(at start: Int, step: Int, across: Range<Int>, limit: Int) -> Bool {
                guard across.lowerBound >= 2, across.upperBound + 2 <= limit else { return false }
                let color = pixels[start + (across.lowerBound - 2) * step]
                guard color.distance(to: paper) > 6,
                      pixels[start + (across.upperBound + 1) * step].distance(to: color) <= 6 else { return false }
                return across.allSatisfy { pixels[start + $0 * step].distance(to: color) <= 6 }
            }
            let columns = xs.filter { !rule(at: $0, step: width, across: ys, limit: height) }
            for y in ys {
                if y % 64 == 0 { try Task.checkCancellation() }
                if rule(at: y * width, step: 1, across: xs, limit: width) { continue }
                for x in columns {
                    if shouldErase(pixels[y * width + x]) {
                        pixels[y * width + x] = paper
                    }
                }
            }
        }

        func removeVerifiedShape(_ shape: WordShape) -> Bool {
            guard shape.stroke == nil, let color = shape.fill,
                  let region = box(shape.rect), region.x.count * region.y.count <= 2_000_000 else { return false }
            let ink = Pixel.fromRGB(color)
            let paper = Pixel(repeating: 255)
            let contrast = ink.distance(to: paper)
            guard contrast > 8 else { return false }
            let left = Int(ceil(shape.rect.minX * sx)), right = Int(floor(shape.rect.maxX * sx))
            let top = Int(ceil(shape.rect.minY * sy)), bottom = Int(floor(shape.rect.maxY * sy))
            var matches = 0
            for y in region.y {
                for x in region.x {
                    let pixel = pixels[y * width + x]
                    if pixel.distance(to: ink) <= 10 {
                        matches += 1
                    } else {
                        guard x < left || x >= right || y < top || y >= bottom,
                              pixel.isBlend(paper, ink, fraction: pixel.distance(to: paper),
                                            scale: contrast, tolerance: 28) else { return false }
                    }
                }
            }
            let interior = max(0, right - left) * max(0, bottom - top)
            let solidEnough = matches * 10 >= region.x.count * region.y.count * 7
                || (interior > 0 && matches >= interior)
            guard solidEnough else { return false }
            for y in region.y {
                for x in region.x { pixels[y * width + x] = paper }
            }
            return true
        }

        func graphics(from image: CGImage) throws -> [WordGraphic] {
            var regions = [Box]()
            var splits = 127
            try partition(Box(x: 0..<width, y: 0..<height), depth: 0, splits: &splits, into: &regions)
            let meaningful = regions.filter { $0.x.count >= 3 && $0.y.count >= 3 }
            guard !meaningful.isEmpty else { return [] }
            defer { withExtendedLifetime(context) {} }
            return try meaningful.map { region in
                let data = try PDFWordImages.crop(image, rect: region.rect, edited: pixels)
                let rect = CGRect(x: CGFloat(region.x.lowerBound) / sx, y: CGFloat(region.y.lowerBound) / sy,
                                  width: CGFloat(region.x.count) / sx, height: CGFloat(region.y.count) / sy)
                return WordGraphic(png: data, rect: rect)
            }
        }

        private func partition(_ box: Box, depth: Int, splits: inout Int, into result: inout [Box]) throws {
            var rows = [Bool](repeating: false, count: box.y.count)
            var columns = [Bool](repeating: false, count: box.x.count)
            for y in box.y {
                if y % 64 == 0 { try Task.checkCancellation() }
                for x in box.x {
                    let pixel = pixels[y * width + x]
                    if min(pixel.x, pixel.y, pixel.z) < 248 {
                        rows[y - box.y.lowerBound] = true
                        columns[x - box.x.lowerBound] = true
                    }
                }
            }
            let bandGap = max(2, Int(ceil(min(CGFloat(height), sy * 4.5))))
            let bands = spans(rows, offset: box.y.lowerBound, gap: bandGap)
            let gutters = spans(columns, offset: box.x.lowerBound, gap: max(3, Int(ceil(min(12, sx * 3)))))
            guard let top = bands.first?.lowerBound, let bottom = bands.last?.upperBound,
                  let left = gutters.first?.lowerBound, let right = gutters.last?.upperBound else { return }
            let xs = left..<right, ys = top..<bottom
            let parts = bands.count > 1 ? bands.map { Box(x: xs, y: $0) } : gutters.map { Box(x: $0, y: ys) }
            guard depth < 6, parts.count > 1, parts.count - 1 <= splits else {
                result.append(Box(x: xs, y: ys))
                return
            }
            splits -= parts.count - 1
            for part in parts { try partition(part, depth: depth + 1, splits: &splits, into: &result) }
        }

        private func spans(_ projection: [Bool], offset: Int, gap: Int) -> [Range<Int>] {
            var result = [Range<Int>]()
            var start = -1, end = -1
            for i in projection.indices where projection[i] {
                if start >= 0 && i - end >= gap {
                    result.append((offset + start)..<(offset + end))
                    start = -1
                }
                if start < 0 { start = i }
                end = i + 1
            }
            if start >= 0 { result.append((offset + start)..<(offset + end)) }
            return result
        }
    }
}

private extension SIMD4 where Scalar == UInt8 {
    static func fromRGB(_ rgb: UInt32) -> Self {
        Self(UInt8((rgb >> 16) & 255), UInt8((rgb >> 8) & 255), UInt8(rgb & 255), 255)
    }

    var packedRGB: UInt32 { UInt32(x) << 16 | UInt32(y) << 8 | UInt32(z) }

    func distance(to other: Self) -> Int {
        Swift.max(abs(Int(x) - Int(other.x)), abs(Int(y) - Int(other.y)), abs(Int(z) - Int(other.z)))
    }

    func isBlend(_ paper: Self, _ ink: Self, fraction: Int, scale: Int, tolerance: Int) -> Bool {
        for i in 0..<3 {
            let difference = (Int(self[i]) - Int(paper[i])) * scale
            let expected = (Int(ink[i]) - Int(paper[i])) * fraction
            if abs(difference - expected) > tolerance * scale { return false }
        }
        return true
    }
}
