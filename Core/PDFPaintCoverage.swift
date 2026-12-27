#if canImport(PDFKit)
import PDFKit

/// A short filled patch can cover exactly a sign, a decimal point or a
/// single digit. Sampling only the ends of a word cannot prove it survived.
/// Track the bounds of paint *after* text in unrotated PDF coordinates.
/// Uncertain pages keep their final appearance instead of hidden strings.
final class PDFPaintCoverage {
    private struct Style {
        var transform = CGAffineTransform.identity
        var width: CGFloat = 1
        var complexClip = false
        var clip = CGRect.infinite
    }

    private struct Patch {
        let rect: CGRect
        // Only an ordinary solid rectangle can be a cell background.
        let precedingText: Int?
    }

    private var style = Style()
    private var stack = [Style]()
    private var path: CGRect?
    private var rectangle = false
    private var points = 0
    private var hasCurve = false
    private var currentPoint: CGPoint?
    private var firstPoint: CGPoint?
    private var edges = [CGRect]()
    private var straight = true
    private var subpaths = 0
    private var printedText = false
    private var hasBackdrop = false
    private var patches = [Patch]()
    private var textBytes = [UInt8]()
    private var canMatchOrder = true
    private var valid = true
    private(set) var needsContrast = false

    func save() {
        guard valid, stack.count < 256 else { valid = false; return }
        stack.append(style)
    }

    func restore() {
        guard let previous = stack.popLast() else { valid = false; return }
        style = previous
    }

    func beginText(_ scanner: CGPDFScannerRef, array: Bool, colored: Bool, nearWhite: Bool) {
        if style.complexClip || style.clip.isEmpty { valid = false }
        // White glyphs on bare paper cannot be authenticated by a speck of
        // neighbouring ink inside a rounded glyph box.
        if nearWhite && !hasBackdrop { valid = false }
        if colored || !style.clip.isInfinite { needsContrast = true }
        printedText = true
        guard valid, canMatchOrder else { return }
        // PDFKit may reorder text and insert whitespace. Only use the order
        // of drawing commands if the full visible-character sequence agrees.
        // A font-specific encoding must never be guessed from string length.
        if array {
            var items: CGPDFArrayRef?
            guard CGPDFScannerPopArray(scanner, &items), let items, CGPDFArrayGetCount(items) <= 32_000
            else { canMatchOrder = false; return }
            for i in 0..<CGPDFArrayGetCount(items) {
                var string: CGPDFStringRef?
                var adjustment: CGPDFReal = 0
                if CGPDFArrayGetString(items, i, &string), let string {
                    appendText(string)
                    if !canMatchOrder { return }
                } else if !CGPDFArrayGetNumber(items, i, &adjustment) {
                    canMatchOrder = false
                    return
                }
            }
        } else {
            var string: CGPDFStringRef?
            guard CGPDFScannerPopString(scanner, &string), let string else { canMatchOrder = false; return }
            appendText(string)
        }
    }

    private func appendText(_ string: CGPDFStringRef) {
        let count = CGPDFStringGetLength(string)
        if count == 0 { return }
        let bytes: UnsafePointer<UInt8>? = CGPDFStringGetBytePtr(string)
        guard let bytes, count <= 32_000 - textBytes.count else { canMatchOrder = false; return }
        for byte in UnsafeBufferPointer(start: bytes, count: count) where byte != 32 {
            guard (33...126).contains(byte) else { canMatchOrder = false; return }
            textBytes.append(byte)
        }
    }

    func matrix(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        let m = CGAffineTransform(a: a, b: b, c: c, d: d, tx: x, ty: y).concatenating(style.transform)
        guard [m.a, m.b, m.c, m.d, m.tx, m.ty].allSatisfy(\.isFinite),
              m.a * m.d != m.b * m.c else { valid = false; return }
        style.transform = m
    }

    func lineWidth(_ value: CGFloat) {
        guard value.isFinite, value >= 0 else { valid = false; return }
        style.width = value
    }

    func operands(_ scanner: CGPDFScannerRef, _ n: Int) -> [CGFloat]? {
        guard valid else { return nil }
        var values = [CGFloat](repeating: 0, count: n)
        for i in values.indices.reversed() {
            var value: CGPDFReal = 0
            guard CGPDFScannerPopNumber(scanner, &value), value.isFinite else { valid = false; return nil }
            values[i] = CGFloat(value)
        }
        return values
    }

    private func edge(to point: CGPoint) {
        defer { currentPoint = point }
        guard straight, let prior = currentPoint, prior.x == point.x || prior.y == point.y,
              edges.count < 2048 else { straight = false; return }
        edges.append(CGRect(x: prior.x, y: prior.y, width: point.x - prior.x, height: point.y - prior.y).standardized)
    }

    func closePath() {
        if let firstPoint, currentPoint != firstPoint { edge(to: firstPoint) }
    }

    // Quartz can spell a rectangle as a sequence of moves and lines. Verify
    // all four sides of one closed contour before treating it as a background.
    private func enclosesRectangle(_ box: CGRect) -> Bool {
        guard straight, subpaths == 1, edges.count == 4, !box.isEmpty else { return false }
        return edges.contains { $0.width == box.width && $0.minY == box.minY }
            && edges.contains { $0.width == box.width && $0.minY == box.maxY }
            && edges.contains { $0.height == box.height && $0.minX == box.minX }
            && edges.contains { $0.height == box.height && $0.minX == box.maxX }
    }

    func append(_ scanner: CGPDFScannerRef, count: Int, isRectangle: Bool = false, move: Bool = false) {
        guard let v = operands(scanner, count) else { return }
        let m = style.transform
        if isRectangle {
            subpaths += 1
            let box = CGRect(x: v[0], y: v[1], width: v[2], height: v[3]).standardized.applying(m)
            let aligned = (m.b == 0 && m.c == 0) || (m.a == 0 && m.d == 0)
            rectangle = path == nil && aligned
            if !aligned { straight = false }
            firstPoint = CGPoint(x: v[0], y: v[1]).applying(m)
            currentPoint = firstPoint
            edge(to: CGPoint(x: v[0] + v[2], y: v[1]).applying(m))
            edge(to: CGPoint(x: v[0] + v[2], y: v[1] + v[3]).applying(m))
            edge(to: CGPoint(x: v[0], y: v[1] + v[3]).applying(m))
            closePath()
            path = path.map { $0.union(box) } ?? box
        } else {
            if count > 2 { hasCurve = true; straight = false }
            rectangle = false
            for i in stride(from: 0, to: count, by: 2) {
                let point = CGPoint(x: v[i], y: v[i + 1]).applying(m)
                if move {
                    subpaths += 1
                    currentPoint = point
                    firstPoint = point
                } else {
                    edge(to: point)
                }
                let box = CGRect(origin: point, size: .zero)
                path = path.map { $0.union(box) } ?? box
            }
        }
        points += 1
        if path?.isInfinite != false || path?.midX.isFinite != true || path?.midY.isFinite != true {
            valid = false
        }
    }

    func clip() {
        guard let path, rectangle else { style.complexClip = true; return }
        style.clip = style.clip.intersection(path)
    }

    func clear() {
        path = nil
        currentPoint = nil
        firstPoint = nil
        edges.removeAll(keepingCapacity: true)
        straight = true
        subpaths = 0
        rectangle = false
        hasCurve = false
        points = 0
    }

    func finish(fill: Bool, stroke: Bool) {
        defer { clear() }
        guard valid, let path else { return }
        hasBackdrop = true
        guard printedText else { return }
        let m = style.transform
        let thickness = style.width * max(hypot(m.a, m.b), hypot(m.c, m.d))
        // Fine curves and segmented contours are common in CJK headings.
        // They must also pass an independent character contrast check.
        let outline = (hasCurve && points >= 4) || (!rectangle && points >= 10 && thickness <= 0.3
            && max(path.width, path.height) <= 18)
        if stroke && !fill && outline && thickness <= 0.5 && max(path.width, path.height) < 48 {
            needsContrast = true
            return
        }
        let radius = stroke ? max(0.25, thickness / 2) : 0
        // An axis-aligned stroke paints only the edges. Treating the whole
        // path envelope as filled rejects even an empty frame around a table.
        if stroke && !fill && straight && !edges.isEmpty {
            for edge in edges { record(edge.insetBy(dx: -radius, dy: -radius)) }
        } else {
            if fill { closePath() }
            let background = fill && !stroke && (rectangle || enclosesRectangle(path))
            record(path.insetBy(dx: -radius, dy: -radius), background: background)
        }
    }

    func image() {
        hasBackdrop = true
        record(CGRect(x: 0, y: 0, width: 1, height: 1).applying(style.transform))
    }

    func unknownPaint() {
        hasBackdrop = true
        if printedText { valid = false }
    }

    private func record(_ rect: CGRect, background: Bool = false) {
        guard printedText, valid else { return }
        guard !rect.isInfinite, rect.midX.isFinite, rect.midY.isFinite,
              patches.count < 2048 else { valid = false; return }
        let target = rect.intersection(style.clip)
        if !target.isEmpty {
            patches.append(Patch(rect: target, precedingText: background && canMatchOrder ? textBytes.count : nil))
        }
    }

    func permits(_ page: PDFPage) throws -> Bool {
        guard valid, stack.isEmpty else { return false }
        guard printedText, !patches.isEmpty else { return true }
        let count = page.numberOfCharacters
        guard count > 0, count <= 32_000, count * patches.count <= 2_000_000,
              let text = page.string, text.utf16.count == count else { return false }
        let indexing = WordGlyphBox.indexing(text, rotated: page.rotation % 180 != 0) {
            page.characterBounds(at: $0)
        }
        guard indexing != .ambiguous else { return false }
        let ordered = canMatchOrder && text.filter { !$0.isWhitespace }.utf8.elementsEqual(textBytes)
        var index = 0
        var ordinal = 0
        for char in text {
            if index % 128 == 0 { try Task.checkCancellation() }
            if char.isNewline, indexing == .compact { continue }
            defer { index += char.utf16.count }
            guard !char.isWhitespace else { continue }
            var glyph = CGRect.null
            for i in index..<(index + char.utf16.count) {
                let box = page.characterBounds(at: i)
                if !box.isEmpty { glyph = glyph.union(box) }
            }
            guard !glyph.isEmpty, !glyph.isInfinite, glyph.midX.isFinite, glyph.midY.isFinite else { return false }
            for patch in patches where patch.rect.intersects(glyph) {
                // A later full-cell background is benign only for text drawn
                // on top of it. Require pixel evidence for every such page.
                guard ordered, let prior = patch.precedingText, ordinal >= prior,
                      patch.rect.contains(glyph) else { return false }
                needsContrast = true
            }
            ordinal += 1
        }
        return true
    }
}
#endif
