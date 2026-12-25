import Foundation

/// Meridional sections of centered, sequential surfaces in prescription units.
struct LensSection: Sendable {
    struct Point: Sendable {
        let x: Double
        let y: Double
    }

    struct Profile: Sendable {
        let number: Int
        let vertex: Double
        let stop: Bool
        let isImage: Bool
        let points: [Point]
    }

    struct Element: Sendable {
        let front: Int
        let back: Int
        let glass: String
        let outline: [Point]
    }

    /// Default view bounds in prescription units.
    let minX: Double
    let maxX: Double
    let halfHeight: Double
    let fullMinX: Double
    let fullMaxX: Double
    let fullHalfHeight: Double
    let objectIsOutsideFocus: Bool
    let imageIsOutsideFocus: Bool
    let profiles: [Profile]
    let focusedProfiles: [Profile]
    let firstFocusedSurfaceNumber: Int?
    /// Whether any preceding optical profiles were left out of the lens view.
    var hasProfilesOutsideFocus: Bool {
        guard let firstFocusedSurfaceNumber else { return false }
        return profiles.first?.number != firstFocusedSurfaceNumber
    }
    let elements: [Element]
    let objectVertex: Double?
    let imageVertex: Double?
    let notice: String?

    init(_ document: OpticsDocument) {
        var profiles = [Profile]()
        var firstGlassProfileIndex: Int?
        var elements = [Element]()
        var objectVertex: Double?
        var imageVertex: Double?
        var vertex = 0.0
        var previous: (surface: OpticsDocument.Surface, profile: Profile?)?
        var omissions = [String]()
        var unsupported = 0
        var missingApertures = 0
        var invalidShapes = 0
        var omittedElements = 0

        for surface in document.surfaces {
            if surface.isObject {
                if let distance = surface.thickness, distance.isFinite,
                   document.isZemax || abs(distance) < 1e10 {
                    objectVertex = -distance
                } else if surface.thickness != nil {
                    omissions.append("无穷远物面未纳入图中。")
                }
                if surface.changesCoordinates {
                    omissions.append("物面含偏心或倾斜，无法按共轴截面绘制。")
                    break
                }
                continue
            }
            if let previous {
                guard let spacing = previous.surface.thickness, spacing.isFinite,
                      (vertex + spacing).isFinite else {
                    omissions.append("面间距缺失或无效，已略过后续面。")
                    break
                }
                vertex += spacing
            }
            if surface.changesCoordinates {
                omissions.append("S\(surface.number) 含坐标变换，已略过该面及后续面。")
                break
            }
            if surface.isImage { imageVertex = vertex }

            let profile: Profile?
            let supportsShape = ["", "STANDARD", "SPH", "CON", "像面"].contains(surface.kind.uppercased())
            if !supportsShape || surface.hasUnsupportedShape || surface.hasUnsupportedAperture {
                unsupported += 1
                profile = nil
            } else if let aperture = surface.semiDiameter, aperture > 0, aperture.isFinite {
                if let points = Self.points(surface, vertex: vertex, aperture: aperture) {
                    profile = Profile(number: surface.number, vertex: vertex, stop: surface.stop,
                                      isImage: surface.isImage, points: points)
                } else {
                    invalidShapes += 1
                    profile = nil
                }
            } else {
                if !surface.isImage { missingApertures += 1 }
                profile = nil
            }
            if let profile {
                if firstGlassProfileIndex == nil, !surface.isImage, Self.isGlass(surface.glass) {
                    firstGlassProfileIndex = profiles.count
                }
                profiles.append(profile)
            }

            if let previous, Self.isGlass(previous.surface.glass) {
                if let front = previous.profile, let back = profile,
                   let element = Self.element(front: front, frontSurface: previous.surface,
                                              back: back, backSurface: surface) {
                    elements.append(element)
                } else {
                    omittedElements += 1
                }
            }
            previous = (surface, profile)
        }

        if unsupported > 0 { omissions.append("已略过 \(unsupported) 个含特殊面型或复杂口径的面。") }
        if missingApertures > 0 { omissions.append("已略过 \(missingApertures) 个缺少有效半口径的面。") }
        if invalidShapes > 0 { omissions.append("已略过 \(invalidShapes) 个曲率缺失或几何无效的面。") }
        if omittedElements > 0 { omissions.append("\(omittedElements) 段玻璃因轮廓缺失、相交或厚度无效而未填充。") }
        if profiles.isEmpty { omissions.append("当前面表没有可绘制的截面轮廓。") }

        let lensProfiles = profiles[(firstGlassProfileIndex ?? 0)...]
        var lensBounds = Bounds()
        for profile in lensProfiles where !profile.isImage { lensBounds.include(profile) }

        let hideObject = objectVertex.map { firstGlassProfileIndex != nil || lensBounds.isDistant($0) } ?? false
        let hideImage = imageVertex.map(lensBounds.isDistant) ?? false
        let focusedProfiles = lensProfiles.filter { !hideImage || !$0.isImage }

        var focused = Bounds()
        for profile in focusedProfiles { focused.include(profile) }
        var full = Bounds()
        for profile in profiles { full.include(profile) }
        if let objectVertex {
            full.include(x: objectVertex)
            if !hideObject { focused.include(x: objectVertex) }
        }
        if let imageVertex {
            full.include(x: imageVertex)
            if !hideImage { focused.include(x: imageVertex) }
        }

        self.profiles = profiles
        self.focusedProfiles = focusedProfiles
        firstFocusedSurfaceNumber = firstGlassProfileIndex.map { profiles[$0].number }
        self.elements = elements
        self.objectVertex = objectVertex
        self.imageVertex = imageVertex
        minX = focused.low.isFinite ? focused.low : 0
        maxX = focused.high.isFinite ? focused.high : 0
        halfHeight = focused.height
        fullMinX = full.low.isFinite ? full.low : 0
        fullMaxX = full.high.isFinite ? full.high : 0
        fullHalfHeight = full.height
        objectIsOutsideFocus = hideObject
        imageIsOutsideFocus = hideImage
        notice = omissions.isEmpty ? nil : omissions.joined()
    }

    private struct Bounds {
        var low = Double.infinity
        var high = -Double.infinity
        var height = 0.0

        mutating func include(x: Double) {
            low = min(low, x)
            high = max(high, x)
        }

        mutating func include(_ profile: Profile) {
            for point in profile.points {
                include(x: point.x)
                height = max(height, abs(point.y))
            }
        }

        func isDistant(_ x: Double) -> Bool {
            guard low.isFinite, high.isFinite else { return false }
            let gap = max(low - x, x - high)
            // Keep nearby conjugates in view. Measure the gap against the larger of
            // the axial lens span or diameter so thin lenses still get a useful view.
            let lensExtent = max(high - low, 2 * height)
            return gap / 3 > lensExtent
        }
    }

    private static func points(_ surface: OpticsDocument.Surface, vertex: Double, aperture: Double) -> [Point]? {
        guard let radius = surface.radius else { return nil }
        let conic = surface.conic ?? 0
        var points = [Point]()
        for sample in -24...24 {
            let y = aperture * (Double(sample) / 24)
            // Rationalized sag equation, retaining the sign of the curvature.
            let relativeHeight = radius.isInfinite ? 0 : y / radius
            let squareRootArgument = 1 - ((1 + conic) * relativeHeight) * relativeHeight
            guard squareRootArgument >= -Double.ulpOfOne * 8 else { return nil }
            let sag = y * (relativeHeight / (1 + sqrt(max(0, squareRootArgument))))
            let x = vertex + sag
            guard x.isFinite else { return nil }
            points.append(Point(x: x, y: y))
        }
        return points
    }

    private static func isGlass(_ material: String) -> Bool {
        !["", "AIR", "VACUUM", "MIRROR", "REFL", "REFLECT"].contains(material.uppercased())
    }

    private static func element(front: Profile, frontSurface: OpticsDocument.Surface,
                                back: Profile, backSurface: OpticsDocument.Surface) -> Element? {
        guard front.vertex != back.vertex,
              let frontEdge = front.points.last, let backEdge = back.points.last else { return nil }
        let aperture = min(frontEdge.y, backEdge.y)
        guard let frontPoints = points(frontSurface, vertex: front.vertex, aperture: aperture),
              let backPoints = points(backSurface, vertex: back.vertex, aperture: aperture) else { return nil }
        let increasing = front.vertex < back.vertex
        guard zip(frontPoints, backPoints).allSatisfy({ increasing ? $0.x <= $1.x : $0.x >= $1.x }) else {
            return nil
        }
        return Element(front: front.number, back: back.number, glass: frontSurface.glass,
                       outline: frontPoints + backPoints.reversed())
    }
}
