import Foundation

/// Size targets are upper bounds, not requests to minimize every file.
/// Try the first acceptable encoding, keeping the high-quality copy on a miss.
enum CompressionPolicy {
    typealias Encoding = (edge: Int, quality: CGFloat)
    static let photos: [Encoding] = [
        (3200, 0.94), (2600, 0.83), (2200, 0.72), (1800, 0.63),
        (1450, 0.55), (1200, 0.48), (960, 0.42)
    ]
    static let scans: [Encoding] = [
        (2000, 0.76), (1560, 0.63), (1220, 0.53), (960, 0.44)
    ]

    private static let smallEdge = 960
    private static let smallQuality: CGFloat = 0.72

    /// A small original has little detail to spare. Lowering the quality
    /// of a 400 px receipt to match a much larger page can erase fine type.
    static func quality(_ requested: CGFloat, pixels: Int) -> CGFloat {
        pixels < smallEdge ? max(requested, smallQuality) : requested
    }

    static func atQualityFloor(_ requested: CGFloat, pixels: Int) -> Bool {
        pixels < smallEdge && requested <= smallQuality
    }

    /// Only an image occupying most of the visible page is a scan. Do not
    /// count off-page pixels, multiple small tiles, or a cropped enlargement.
    static func coversPage(_ image: CGRect, page: CGRect, clip: CGRect) -> Bool {
        for box in [page, image, clip] {
            guard !box.isEmpty, !box.isNull, !box.isInfinite,
                  box.origin.x.isFinite, box.origin.y.isFinite,
                  box.size.width > 0, box.size.height > 0, (box.width * box.height).isFinite,
                  box.maxX.isFinite, box.maxY.isFinite else { return false }
        }
        guard page.insetBy(dx: -1, dy: -1).contains(image),
              clip.insetBy(dx: -1, dy: -1).contains(image) else { return false }
        let visible = image.intersection(page).intersection(clip)
        return !visible.isEmpty && visible.width * visible.height >= page.width * page.height * 0.60
    }

    /// Match the old split-on-whitespace comparison without keeping two
    /// arrays of every word on a dense page. Preserve every word boundary.
    static func sameWords(_ lhs: String, _ rhs: String, progress: Progress) throws -> Bool {
        try Task.checkCancellation()
        if progress.isCancelled { throw CancellationError() }
        var remaining = 4096
        func word(_ string: String, _ position: inout String.Index) throws -> Substring? {
            var start: String.Index?
            while position < string.endIndex {
                if remaining == 0 {
                    try Task.checkCancellation()
                    if progress.isCancelled { throw CancellationError() }
                    remaining = 4096
                }
                remaining -= 1
                if string[position].isWhitespace {
                    if let start { return string[start..<position] }
                } else if start == nil {
                    start = position
                }
                string.formIndex(after: &position)
            }
            return start.map { string[$0...] }
        }
        var left = lhs.startIndex, right = rhs.startIndex
        while let a = try word(lhs, &left) {
            guard let b = try word(rhs, &right), a == b else { return false }
        }
        return try word(rhs, &right) == nil
    }
}
