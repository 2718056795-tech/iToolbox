import Foundation

/// What was on the paper before the first text operator. Work in the same
/// unrotated coordinates as PDFKit. No text or page pixels are retained.
struct PDFPaintBackdrop {
    enum Evidence: Equatable {
        case paper
        case uniform
        case exclude(CGRect)
        case verifyInk
    }

    private struct Mark {
        let rect: CGRect
        let solid: Bool
    }

    private var marks = [Mark]()
    private var uncertain = false
    var isEmpty: Bool { marks.isEmpty && !uncertain }

    mutating func add(_ rect: CGRect, solid: Bool = false) {
        guard !uncertain, !rect.isNull else { return }
        guard !rect.isInfinite, rect.midX.isFinite, rect.midY.isFinite else {
            uncertain = true
            return
        }
        guard !rect.isEmpty else { return }
        guard marks.count < 2_048 else { uncertain = true; return }
        marks.append(Mark(rect: rect, solid: solid))
    }

    func withinBudget(characters: Int) -> Bool {
        !uncertain && (1...32_000).contains(characters) && characters * marks.count <= 2_000_000
    }

    /// The contrast pass rounds outwards to whole pixels. A panel edge
    /// within one pixel of a glyph can therefore enter its sample even
    /// when the panel contains the entire PDFKit box. Quarter turns swap
    /// both dimensions and leave the scale unchanged.
    static func samplePadding(media: CGRect, crop: CGRect) -> CGFloat? {
        guard let (area, target) = PDFRaster.recognition.layout(mediaBox: media, cropBox: crop,
                                                               sourceRotation: 0, rotation: 0) else { return nil }
        return max(area.width / target.width, area.height / target.height)
    }

    /// A cell covering the whole glyph provides uniform paper. A second
    /// mark in the cell can give an invisible glyph apparent contrast. Never
    /// infer that the last fill erased earlier marks (it may be translucent).
    func evidence(for glyph: CGRect, shaded: Bool = false) -> Evidence {
        guard !uncertain else { return .verifyInk }
        var backed = shaded
        var partial: CGRect?
        for mark in marks {
            let rect = mark.rect
            guard rect.minX < glyph.maxX, rect.maxX > glyph.minX,
                  rect.minY < glyph.maxY, rect.maxY > glyph.minY else { continue }
            if rect.minX <= glyph.minX, rect.maxX >= glyph.maxX,
               rect.minY <= glyph.minY, rect.maxY >= glyph.maxY {
                guard mark.solid, partial == nil else { return .verifyInk }
                backed = true
            } else {
                guard !backed, partial == nil else { return .verifyInk }
                partial = rect.intersection(glyph)
            }
        }
        // A lone rule on plain paper must not authenticate the text, nor
        // should it force every ordinary underlined word into an image.
        if let partial {
            // Excluding a broad panel could also discard every visible
            // stroke of white lettering. Require actual glyph contribution.
            if partial.width * 2 >= glyph.width && partial.height * 2 >= glyph.height { return .verifyInk }
            return .exclude(partial)
        }
        return backed ? .uniform : .paper
    }

    /// Both rectangles are in final raster coordinates, with a bottom-left
    /// origin. Byte rows start at the top. Exclude the antialias fringe too.
    static func hasContrast(_ pixels: UnsafeRawBufferPointer, width: Int, height: Int,
                            in box: CGRect, excluding mark: CGRect?) -> Bool {
        guard width > 0, height > 0, pixels.count / width >= height,
              !box.isEmpty, box.minX >= 0, box.maxX <= CGFloat(width),
              box.minY >= 0, box.maxY <= CGFloat(height) else { return false }
        let left = Int(box.minX), right = Int(box.maxX)
        let top = height - Int(box.maxY), bottom = height - Int(box.minY)
        var skipX = 0..<0, skipY = 0..<0
        if let mark {
            guard mark.midX.isFinite, mark.midY.isFinite else { return false }
            let cut = mark.integral.insetBy(dx: -1, dy: -1).intersection(box)
            if !cut.isEmpty {
                skipX = Int(cut.minX)..<Int(cut.maxX)
                skipY = (height - Int(cut.maxY))..<(height - Int(cut.minY))
            }
        }
        var low: UInt8 = 255, high: UInt8 = 0
        for y in top..<bottom {
            let interrupted = skipY.contains(y)
            for x in left..<right {
                if interrupted && skipX.contains(x) { continue }
                let shade = pixels[y * width + x]
                low = min(low, shade)
                high = max(high, shade)
                if Int(high) - Int(low) > 12 { return true }
            }
        }
        return false
    }
}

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
        var asciiFont = false
        var solidFill = true
        var complexClip = false
        var clip = CGRect.infinite
    }

    private struct Patch {
        let rect: CGRect
        // Only an ordinary solid rectangle can be a cell background.
        let precedingText: Int?
        let solidFill: Bool
    }

    private struct TextClip {
        let rect: CGRect
        // A missing range means that this font/string cannot be mapped
        // locally. A full-page clip can still be proved geometrically.
        let bytes: Range<Int>?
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
    private var pendingClip = false
    private(set) var printedText = false
    private var hasBackdrop = false
    private var backdrop = PDFPaintBackdrop()
    private(set) var exclusions = [Int: CGRect]()
    private var patches = [Patch]()
    private var textBytes = [UInt8]()
    private var textClips = [TextClip]()
    private var remainingBytes = 256_000
    private var canMatchOrder = true
    private var valid = true
    private(set) var needsContrast = false

    var scaleArea: CGFloat {
        let m = style.transform
        return abs(m.a * m.d - m.b * m.c)
    }

    func save() {
        guard valid, stack.count < 256 else { valid = false; return }
        stack.append(style)
    }

    func restore() {
        guard let previous = stack.popLast() else { valid = false; return }
        style = previous
    }

    func beginText(_ scanner: CGPDFScannerRef, array: Bool, colored: Bool, nearWhite: Bool) {
        if pendingClip || style.complexClip || style.clip.isEmpty { valid = false }
        // White glyphs on bare paper cannot be authenticated by a speck of
        // neighbouring ink inside a rounded glyph box.
        if nearWhite && !hasBackdrop { valid = false }
        if colored || !style.clip.isInfinite { needsContrast = true }
        printedText = true
        guard valid else { return }
        let start = textBytes.count
        let ascii = readText(scanner, array: array)
        if !ascii {
            textBytes.removeSubrange(start...)
            canMatchOrder = false
        }
        guard !style.clip.isInfinite else { return }
        if ascii && style.asciiFont && start == textBytes.count { return }
        guard textClips.count < 32_000 else { valid = false; return }
        let range = ascii && style.asciiFont ? start..<textBytes.count : nil
        textClips.append(TextClip(rect: style.clip, bytes: range))
    }

    func setASCIIFont(_ known: Bool) { style.asciiFont = known }
    func setSolidFill(_ solid: Bool) { style.solidFill = solid }

    // Read subsequent runs independently even after a subset/CID string
    // invalidates the page-wide order used to authenticate cell shading.
    private func readText(_ scanner: CGPDFScannerRef, array: Bool) -> Bool {
        if !array {
            var string: CGPDFStringRef?
            guard CGPDFScannerPopString(scanner, &string), let string else { return false }
            return appendText(string)
        }
        var items: CGPDFArrayRef?
        guard CGPDFScannerPopArray(scanner, &items), let items, CGPDFArrayGetCount(items) <= 32_000
        else { return false }
        for i in 0..<CGPDFArrayGetCount(items) {
            var string: CGPDFStringRef?
            var adjustment: CGPDFReal = 0
            if CGPDFArrayGetString(items, i, &string), let string {
                guard appendText(string) else { return false }
            } else if !CGPDFArrayGetNumber(items, i, &adjustment) {
                return false
            }
        }
        return true
    }

    private func appendText(_ string: CGPDFStringRef) -> Bool {
        let count = CGPDFStringGetLength(string)
        if count == 0 { return true }
        let bytes: UnsafePointer<UInt8>? = CGPDFStringGetBytePtr(string)
        guard let bytes, count <= remainingBytes else { return false }
        remainingBytes -= count
        for byte in UnsafeBufferPointer(start: bytes, count: count) where byte != 32 {
            guard (33...126).contains(byte), textBytes.count < 32_000 else { return false }
            textBytes.append(byte)
        }
        return true
    }

    func matrix(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat) {
        let m = CGAffineTransform(a: a, b: b, c: c, d: d, tx: x, ty: y).concatenating(style.transform)
        let determinant = m.a * m.d - m.b * m.c
        guard [m.a, m.b, m.c, m.d, m.tx, m.ty, determinant].allSatisfy(\.isFinite),
              determinant != 0 else { valid = false; return }
        style.transform = m
    }

    // A Form XObject implicitly clips to its BBox in form coordinates.
    // The bounding rectangle of a skewed quadrilateral would admit corners
    // where no text was painted. Leave such runs to the raster instead.
    func clipForm(to bounds: CGRect) {
        let m = style.transform
        guard (m.b == 0 && m.c == 0) || (m.a == 0 && m.d == 0) else {
            style.complexClip = true
            return
        }
        let box = bounds.standardized.applying(m)
        guard !box.isInfinite, box.midX.isFinite, box.midY.isFinite else { valid = false; return }
        style.clip = style.clip.intersection(box)
    }

    // A path does not cross the boundary between a page and a form stream.
    var hasOpenPath: Bool { path != nil || pendingClip }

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
        // W takes effect only after the path-ending operator. In particular
        // a stroke on the same path can still paint outside the new clip.
        pendingClip = true
    }

    func clear() {
        if pendingClip {
            closePath()
            if let path, rectangle || enclosesRectangle(path) {
                style.clip = style.clip.intersection(path)
            } else {
                style.complexClip = true
            }
            pendingClip = false
        }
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
        let m = style.transform
        let thickness = style.width * max(hypot(m.a, m.b), hypot(m.c, m.d))
        // Fine curves and segmented contours are common in CJK headings.
        // They must also pass an independent character contrast check.
        let outline = (hasCurve && points >= 4) || (!rectangle && points >= 10 && thickness <= 0.3
            && max(path.width, path.height) <= 18)
        if printedText && stroke && !fill && outline && thickness <= 0.5 && max(path.width, path.height) < 48 {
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
            let solid = fill && !stroke && style.solidFill
            let background = solid && (rectangle || enclosesRectangle(path))
            record(path.insetBy(dx: -radius, dy: -radius), background: background, solidFill: solid)
        }
    }

    func image() {
        hasBackdrop = true
        record(CGRect(x: 0, y: 0, width: 1, height: 1).applying(style.transform))
    }

    func unknownPaint() {
        hasBackdrop = true
        if printedText { valid = false }
        else { backdrop.add(style.clip) }
    }

    private func record(_ rect: CGRect, background: Bool = false, solidFill: Bool = false) {
        guard valid else { return }
        guard !rect.isInfinite, rect.midX.isFinite, rect.midY.isFinite,
              patches.count < 2048 else { valid = false; return }
        let target = rect.intersection(style.clip)
        if !target.isEmpty {
            if !printedText {
                backdrop.add(target, solid: background && !style.complexClip)
                return
            }
            patches.append(Patch(rect: target,
                                 precedingText: background && canMatchOrder ? textBytes.count : nil,
                                 solidFill: solidFill))
        }
    }

    enum Proof { case clip, ink }

    func permits(_ page: PDFPage, confirm: (Proof) throws -> Bool) throws -> Bool {
        guard valid, stack.isEmpty, !pendingClip else { return false }
        guard printedText, !patches.isEmpty || !textClips.isEmpty || !backdrop.isEmpty else { return true }
        let count = page.numberOfCharacters
        guard count > 0, count <= 32_000, count * patches.count <= 2_000_000,
              backdrop.withinBudget(characters: count),
              let text = page.string, text.utf16.count == count else { return false }
        let indexing = WordGlyphBox.indexing(text, rotated: page.rotation % 180 != 0) {
            page.characterBounds(at: $0)
        }
        guard indexing != .ambiguous else { return false }
        guard let ref = page.pageRef,
              let padding = PDFPaintBackdrop.samplePadding(media: ref.getBoxRect(.mediaBox),
                                                           crop: ref.getBoxRect(.cropBox)) else { return false }
        let ordered = canMatchOrder && text.filter { !$0.isWhitespace }.utf8.elementsEqual(textBytes)
        var index = 0
        var boxes = [CGRect]()
        var symbols = [UInt8]()
        var bounds = CGRect.null
        var needsInk = false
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
            let sample = glyph.insetBy(dx: -padding, dy: -padding)
            var shaded = false
            for patch in patches where patch.rect.intersects(sample) {
                if !patch.rect.intersects(glyph) {
                    needsContrast = true
                    needsInk = true
                    continue
                }
                // A later full-cell background is benign only for text drawn
                // on top of it. Require pixel evidence for every such page.
                if ordered, let prior = patch.precedingText, boxes.count >= prior,
                   patch.rect.contains(glyph) {
                    shaded = true
                    if !patch.rect.contains(sample) { needsInk = true }
                    continue
                }
                // Non-ASCII fonts or rounded card fills prevent static order
                // proof. Defer enclosing solid fills to pixel-level ink proof,
                // which rejects any patch painted over text (zero glyph delta).
                guard patch.solidFill, patch.rect.contains(glyph) else { return false }
                shaded = true
                needsContrast = true
                needsInk = true
            }
            switch backdrop.evidence(for: sample, shaded: shaded) {
            case .paper: break
            case .uniform: needsContrast = true
            case .exclude(let rect):
                needsContrast = true
                exclusions[index] = rect
            case .verifyInk:
                needsContrast = true
                needsInk = true
            }
            boxes.append(glyph)
            symbols.append(char.asciiValue ?? 0)
            bounds = bounds.union(glyph)
        }
        // A rule already on the page may supply contrast for every hidden
        // glyph. Prove containment independently of that raster evidence.
        var positions = [UInt8: [Int]]()
        var budget = 2_000_000
        var unresolved = false
        // Compare endpoints directly: recomputing a fractional intersection
        // can produce a slightly different width even for an interior box.
        func contains(_ outer: CGRect, _ inner: CGRect) -> Bool {
            !inner.isEmpty && inner.minX >= outer.minX && inner.maxX <= outer.maxX &&
                inner.minY >= outer.minY && inner.maxY <= outer.maxY
        }
        for run in textClips where !contains(run.rect, bounds) {
            try Task.checkCancellation()
            guard let range = run.bytes, !range.isEmpty else {
                unresolved = true
                continue
            }
            // PDFKit can swap identical cells even when the byte sequence
            // agrees. Check every candidate, without joining across a Unicode
            // glyph or disqualifying a cell because of a Type0 heading.
            if positions.isEmpty {
                for (i, byte) in symbols.enumerated() { positions[byte, default: []].append(i) }
            }
            guard let starts = positions[textBytes[range.lowerBound]] else { return false }
            var matched = false
            for start in starts {
                let end = start + range.count
                if end > symbols.count { break }
                budget -= range.count
                guard budget >= 0 else { return false }
                guard symbols[start..<end].elementsEqual(textBytes[range]) else { continue }
                if !boxes[start..<end].allSatisfy({ contains(run.rect, $0) }) {
                    unresolved = true
                    matched = true
                    break
                }
                matched = true
            }
            if !matched { return false }
        }
        // Known partial glyphs and overlays have already failed. Even a
        // correctly mapped ASCII run or an entirely enclosing clip can
        // still have borrowed its only visible ink from the cell background.
        if unresolved { return try confirm(.clip) }
        if needsInk { return try confirm(.ink) }
        return true
    }
}
#endif
