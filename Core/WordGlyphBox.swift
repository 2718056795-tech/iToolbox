import Foundation

/// PDFKit sometimes reports an empty or page-sized box for a visible glyph.
/// Mixed Word export uses these checks so one bad box does not discard the page.
enum WordGlyphBox {
    /// Some PDFKit releases include synthesized line breaks in page.string
    /// but not in the array addressed by characterBounds(at:). Require both
    /// an exact tail deficit and real changes of baseline at the compact
    /// indices. A single bad final digit is not evidence of a global shift.
    static func skipsLineBreaks(_ text: String, rotated: Bool = false,
                                bounds: (Int) -> CGRect) -> Bool {
        let count = text.utf16.count
        guard count > 2, count <= 32_000, text.last?.isWhitespace == false,
              bounds(count - 1).isEmpty else { return false }
        var compact = 0
        var starts = [Int]()
        for character in text {
            if character.isNewline {
                if compact > 0, starts.last != compact { starts.append(compact) }
            } else {
                compact += character.utf16.count
            }
        }
        guard !starts.isEmpty, compact > 0, compact < count,
              !bounds(compact - 1).isEmpty,
              (compact..<count).allSatisfy({ bounds($0).isEmpty }) else { return false }
        func sameLine(_ a: CGRect, _ b: CGRect) -> Bool {
            let delta = rotated ? abs(a.midX - b.midX) : abs(a.midY - b.midY)
            let height = rotated ? max(a.width, b.width) : max(a.height, b.height)
            return delta <= height * 0.6
        }
        var transitions = 0
        for (row, start) in starts.enumerated() {
            let prior = bounds(start - 1), next = bounds(start)
            guard !prior.isEmpty, !next.isEmpty, !prior.isInfinite, !next.isInfinite else { continue }
            let end = row + 1 < starts.count ? starts[row + 1] : compact
            if start + 1 < end {
                let neighbor = bounds(start + 1)
                if !neighbor.isEmpty, !sameLine(next, neighbor) { continue }
            }
            if !sameLine(prior, next) { transitions += 1 }
        }
        return transitions * 2 > starts.count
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
