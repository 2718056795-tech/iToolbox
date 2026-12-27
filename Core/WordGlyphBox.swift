import Foundation

/// PDFKit sometimes reports an empty or page-sized box for a visible glyph.
/// Mixed Word export uses these checks so one bad box does not discard the page.
enum WordGlyphBox {
    enum Indexing { case indexed, compact, ambiguous }

    /// Some PDFKit releases omit synthesized breaks from characterBounds(at:).
    /// A wrong offset can put a covered digit on top of ink from the next row.
    /// Never default to indexed offsets when compact evidence is incomplete.
    static func indexing(_ text: String, rotated: Bool = false,
                         fontSize: (Int) -> CGFloat? = { _ in nil },
                         bounds: (Int) -> CGRect) -> Indexing {
        let count = text.utf16.count
        guard count <= 32_000 else { return .ambiguous }
        var compact = 0
        var boundaries = [(prior: Int, start: Int, leftOffset: Int, rightOffset: Int)]()
        var breaks = 0
        var afterBreak = false
        var indexedLast = -1
        var compactLast = -1
        for character in text {
            if character.isNewline {
                breaks += character.utf16.count
                afterBreak = true
            } else {
                if !character.isWhitespace {
                    if afterBreak { boundaries.append((compactLast, compact, indexedLast, compact + breaks)) }
                    afterBreak = false
                    compactLast = compact
                    indexedLast = compact + breaks
                }
                compact += character.utf16.count
            }
        }
        // Terminal whitespace never needs a glyph. Probe the last visible
        // character, including when the page ends with a synthetic CRLF.
        guard !boundaries.isEmpty else { return .indexed }
        func valid(_ box: CGRect) -> Bool {
            !box.isEmpty && !box.isInfinite && box.midX.isFinite && box.midY.isFinite
        }
        if valid(bounds(indexedLast)) {
            // A trailing space can itself have a box at the indexed offset.
            return indexedLast >= compact ? .indexed : .ambiguous
        }
        guard valid(bounds(compactLast)),
              (compact..<count).allSatisfy({ bounds($0).isEmpty }) else { return .ambiguous }
        func sameLine(_ a: CGRect, _ b: CGRect) -> Bool {
            let delta = rotated ? abs(a.midX - b.midX) : abs(a.midY - b.midY)
            let height = rotated ? max(a.width, b.width) : max(a.height, b.height)
            return delta <= height * 0.6
        }
        // Every break must be accounted for, including one-character rows.
        // PDFKit can also separate two distant cells on the same baseline.
        var hasDistinctRow = false, usedFontMetrics = false
        for (row, boundary) in boundaries.enumerated() {
            guard boundary.prior >= 0 else { return .ambiguous }
            let start = boundary.start
            let prior = bounds(boundary.prior), next = bounds(start)
            guard valid(prior), valid(next) else { return .ambiguous }
            if sameLine(prior, next) {
                let gap = rotated ? abs(next.midY - prior.midY) - (next.height + prior.height) / 2
                                  : abs(next.midX - prior.midX) - (next.width + prior.width) / 2
                let height = rotated ? max(prior.width, next.width) : max(prior.height, next.height)
                if gap <= height {
                    // A glyph box can include the font's leading. A genuine
                    // column gap can exceed one em but be shorter than that
                    // box. Only the mixed writer, after visibility checks,
                    // supplies the verified attributed string's point sizes.
                    guard !rotated, prior.maxX < next.minX, gap > height * 0.85,
                          gap > 1.5 * max(prior.width, next.width),
                          abs(prior.midY - next.midY) < height * 0.08,
                          let a = fontSize(boundary.leftOffset), let b = fontSize(boundary.rightOffset),
                          a.isFinite, b.isFinite, min(a, b) > 0,
                          gap > 1.1 * max(a, b), height < min(a, b) * 1.5
                    else { return .ambiguous }
                    usedFontMetrics = true
                }
            } else {
                hasDistinctRow = true
            }
            let last = row + 1 < boundaries.count ? boundaries[row + 1].prior : compactLast
            if start < last {
                let neighbor = bounds(start + 1)
                if !neighbor.isEmpty, !sameLine(next, neighbor) { return .ambiguous }
            }
        }
        if usedFontMetrics {
            // Independently require a row change and a complete mapping.
            // A missing digit must never be filled with the next cell's ink.
            guard hasDistinctRow else { return .ambiguous }
            var offset = 0
            for character in text where !character.isNewline {
                guard character.utf16.count == 1, character.isWhitespace || valid(bounds(offset)) else {
                    return .ambiguous
                }
                offset += 1
            }
        }
        return .compact
    }

    /// A usable box is finite, non-empty, and no larger than a few ems.
    /// The graphics fixture's `m` was reported as 287 pt wide at 14 pt.
    static func usable(_ rect: CGRect, fontSize: CGFloat) -> Bool {
        guard !rect.isNull, !rect.isInfinite, !rect.isEmpty,
              rect.minX.isFinite, rect.minY.isFinite,
              rect.width.isFinite, rect.height.isFinite else { return false }
        let size = fontSize.isFinite && fontSize > 0 ? fontSize : 12
        return rect.width <= size * 3.2 && rect.height <= size * 3.2
    }

    /// Place a missing glyph immediately after the previous reliable box.
    static func following(_ previous: CGRect, fontSize: CGFloat) -> CGRect {
        let size = fontSize.isFinite && fontSize > 0 ? fontSize : max(previous.height, 12)
        let width = min(max(previous.width, size * 0.45), size * 1.2)
        let height = previous.height.isFinite && previous.height > 0 ? previous.height : size
        let y = previous.minY.isFinite ? previous.minY : 0
        let x = previous.maxX.isFinite ? previous.maxX : 0
        return CGRect(x: x, y: y, width: width, height: height)
    }
}
