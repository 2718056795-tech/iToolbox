import Foundation

/// Preserve whole PDF pages in order. No page can be silently discarded,
/// shrunk below the requested width or split between two files.
struct LongImagePlan {
    static let width = 1_200
    static let limit = 20_000

    enum Issue: Error, Equatable {
        case invalid(Int), oversizedPage(Int), splitRequired
    }
    struct Part: Equatable {
        let indices: Range<Int>
        let height: Int
    }
    let heights: [Int]
    let parts: [Part]

    init(_ sizes: [CGSize], split: Bool) throws {
        guard !sizes.isEmpty else { throw Issue.invalid(0) }
        var start = 0, used = 0
        var heights = [Int]()
        var parts = [Part]()
        for (index, size) in sizes.enumerated() {
            try Task.checkCancellation()
            guard size.width > 0, size.width.isFinite, size.height > 0, size.height.isFinite else {
                throw Issue.invalid(index)
            }
            let height = ceil(CGFloat(Self.width) * size.height / size.width)
            guard height >= 1, height.isFinite, height <= CGFloat(Self.limit) else {
                throw Issue.oversizedPage(index)
            }
            let h = Int(height)
            if h > Self.limit - used {
                guard split else { throw Issue.splitRequired }
                parts.append(Part(indices: start..<index, height: used))
                start = index
                used = 0
            }
            heights.append(h)
            used += h
        }
        parts.append(Part(indices: start..<sizes.count, height: used))
        self.parts = parts
        self.heights = heights
    }
}
