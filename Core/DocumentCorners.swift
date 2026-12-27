import Foundation

/// Page corners in Vision's normalized, lower-left coordinate system.
struct DocumentCorners: Equatable, Sendable {
    let topLeft: CGPoint
    let topRight: CGPoint
    let bottomRight: CGPoint
    let bottomLeft: CGPoint
    let area: CGFloat

    init?(topLeft: CGPoint, topRight: CGPoint, bottomRight: CGPoint, bottomLeft: CGPoint) {
        let points = [topLeft, topRight, bottomRight, bottomLeft]
        guard points.allSatisfy({ (0...1).contains($0.x) && (0...1).contains($0.y) }),
              topLeft.x < topRight.x, bottomLeft.x < bottomRight.x,
              topLeft.y > bottomLeft.y, topRight.y > bottomRight.y else { return nil }
        var twiceArea: CGFloat = 0
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % 4], c = points[(i + 2) % 4]
            let u = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let v = CGPoint(x: c.x - b.x, y: c.y - b.y)
            // Reject crossed or nearly collapsed quads before Core Image
            // calculates an unbounded perspective transform.
            let length = hypot(u.x, u.y)
            guard length >= 0.18,
                  u.x * v.y - u.y * v.x < -0.45 * length * hypot(v.x, v.y) else { return nil }
            twiceArea += a.y * b.x - a.x * b.y
        }
        guard twiceArea >= 0.54 else { return nil }
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomLeft = bottomLeft
        self.bottomRight = bottomRight
        area = twiceArea / 2
    }

    /// Prefer the paper to an internal table. Two similarly sized, offset
    /// sheets require a choice. Never silently throw one of them away.
    static func select(_ candidates: [Self]) -> Self? {
        let sorted = candidates.sorted { $0.area > $1.area }
        guard let best = sorted.first else { return nil }
        for other in sorted.dropFirst() where other.area > best.area * 0.72 {
            for (a, b) in [(best.topLeft, other.topLeft), (best.topRight, other.topRight),
                           (best.bottomLeft, other.bottomLeft), (best.bottomRight, other.bottomRight)] {
                if hypot(a.x - b.x, a.y - b.y) > 0.12 { return nil }
            }
        }
        return best
    }

    func point(_ corner: CGPoint, in extent: CGRect) -> CGPoint {
        CGPoint(x: extent.minX + extent.width * corner.x, y: extent.minY + extent.height * corner.y)
    }
}
