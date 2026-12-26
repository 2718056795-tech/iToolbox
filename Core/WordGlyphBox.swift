import Foundation

/// PDFKit sometimes reports an empty or page-sized box for a visible glyph.
/// Mixed Word export uses these checks so one bad box does not discard the page.
enum WordGlyphBox {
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
