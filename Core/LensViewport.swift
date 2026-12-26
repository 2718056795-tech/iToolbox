import Foundation

/// An equal-scale mapping from lens units to the canvas. Keep pan and zoom
/// separate from the document so neither changes the measured geometry.
struct LensViewport {
    struct Transform: Equatable {
        var zoom: CGFloat = 1
        var pan: CGSize = .zero
    }

    private let size: CGSize
    private let origin: Double
    private let extent: Double
    private let scale: CGFloat
    private let fittedHalfSize: CGSize
    let transform: Transform

    var center: CGPoint {
        CGPoint(x: size.width / 2 + transform.pan.width, y: size.height / 2 + transform.pan.height)
    }

    init?(section: LensSection, size: CGSize, fullRange: Bool, transform: Transform = .init(),
          objectHalfHeight: Double = 0) {
        let minX = fullRange ? section.fullMinX : section.minX
        let maxX = fullRange ? section.fullMaxX : section.maxX
        let height = fullRange ? max(section.fullHalfHeight, objectHalfHeight) : section.halfHeight
        let span = maxX - minX
        let origin = span.isFinite ? minX + span / 2 : minX / 2 + maxX / 2
        let halfSpan = max(maxX - origin, origin - minX)
        let extent = max(halfSpan, height)
        guard extent.isFinite, extent > 0, size.width.isFinite, size.height.isFinite,
              size.width > 32, size.height > 32 else { return nil }

        let widthRatio = CGFloat(halfSpan / extent)
        let heightRatio = CGFloat(height / extent)
        let fit = min((size.width / 2 - 16) / max(.leastNonzeroMagnitude, widthRatio),
                      (size.height / 2 - 16) / max(.leastNonzeroMagnitude, heightRatio))
        let fitted = CGSize(width: widthRatio * fit, height: heightRatio * fit)
        let bounded = Self.bounded(transform, size: size, fit: fitted)
        self.size = size
        self.origin = origin
        self.extent = extent
        self.scale = fit * bounded.zoom
        self.fittedHalfSize = fitted
        self.transform = bounded
    }

    /// Keep the document coordinate under the fingers stationary while pinching,
    /// unless that would reveal blank space beyond the document edge.
    func changed(by factor: CGFloat = 1, at anchor: CGPoint? = nil, drag: CGSize = .zero) -> Transform {
        let zoom = min(20, max(1, transform.zoom * factor))
        let delta = zoom / transform.zoom - 1
        let pivot = anchor ?? CGPoint(x: size.width / 2, y: size.height / 2)
        let pan = CGSize(width: transform.pan.width + (center.x - pivot.x) * delta + drag.width,
                         height: transform.pan.height + (center.y - pivot.y) * delta + drag.height)
        return Self.bounded(Transform(zoom: zoom, pan: pan), size: size, fit: fittedHalfSize)
    }

    private static func bounded(_ value: Transform, size: CGSize, fit: CGSize) -> Transform {
        guard value.zoom.isFinite, value.zoom > 1 else { return Transform() }
        let zoom = min(20, value.zoom)
        func restrict(_ pan: CGFloat, _ half: CGFloat, _ side: CGFloat) -> CGFloat {
            let limit = max(0, half * zoom - side / 2 + 16)
            return pan.isFinite ? max(-limit, min(limit, pan)) : 0
        }
        return Transform(zoom: zoom,
                         pan: CGSize(width: restrict(value.pan.width, fit.width, size.width),
                                     height: restrict(value.pan.height, fit.height, size.height)))
    }

    func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: center.x + CGFloat((x - origin) / extent) * scale,
                y: center.y - CGFloat(y / extent) * scale)
    }

    func point(_ p: LensSection.Point) -> CGPoint { point(p.x, p.y) }

    /// A finite object distance may exceed the whole lens by many orders of
    /// magnitude. Clip in lens space before passing coordinates to CoreGraphics.
    func rayPath(_ ray: LensTrace.Ray, objectVertex: Double?) -> [CGPoint] {
        guard let first = ray.points.first else { return [] }
        let minX = origin - Double(center.x / scale) * extent
        let maxX = origin + Double((size.width - center.x) / scale) * extent
        var result = [CGPoint]()
        func append(_ x: Double, _ y: Double) {
            let p = point(x, y)
            if p.x.isFinite, p.y.isFinite, abs(p.y) <= 1e7 { result.append(p) }
        }
        if first.x > minX {
            let entry = max(minX, objectVertex ?? minX)
            if entry < first.x, entry <= maxX {
                append(entry, first.y + ray.slope * (entry - first.x))
                if first.x > maxX { append(maxX, first.y + ray.slope * (maxX - first.x)) }
            }
        }
        var previous = first
        for current in ray.points {
            if previous.x < current.x {
                for edge in [minX, maxX] where previous.x < edge && current.x > edge {
                    let t = (edge - previous.x) / (current.x - previous.x)
                    append(edge, previous.y * (1 - t) + current.y * t)
                }
            }
            if current.x > maxX { break }
            if current.x >= minX { append(current.x, current.y) }
            previous = current
        }
        return result
    }

    /// Hit-test the shape the user can see, including shoulders and stop markers.
    func surface(at location: CGPoint, in profiles: [LensSection.Profile], tolerance: CGFloat = 16) -> Int? {
        var best = tolerance * tolerance
        var number: Int?
        func consider(_ a: CGPoint, _ b: CGPoint, _ n: Int) {
            let x = b.x - a.x, y = b.y - a.y
            let length = x * x + y * y
            let u = (location.x - a.x) * x + (location.y - a.y) * y
            let t = length > 0 ? max(0, min(1, u / length)) : 0
            let dx = location.x - a.x - t * x, dy = location.y - a.y - t * y
            let d = dx * dx + dy * dy
            if d < best { best = d; number = n }
        }
        for profile in profiles {
            if let aperture = profile.stopOpening {
                for edge in [aperture.lower, aperture.upper] {
                    let p = point(edge)
                    consider(p, CGPoint(x: p.x, y: p.y + (edge.y < 0 ? 10 : -10)), profile.number)
                }
            }
            guard !profile.isStandaloneStop, let start = profile.rimPoints.first else { continue }
            var a = point(start)
            for edge in profile.rimPoints.dropFirst() {
                let b = point(edge)
                consider(a, b, profile.number)
                a = b
            }
        }
        return number
    }
}
