import Foundation

/// Meridional sections of centered, sequential surfaces in prescription units.
struct LensSection: Sendable {
    struct Point: Sendable {
        let x: Double
        let y: Double
    }

    struct Opening: Sendable {
        let lower: Point
        let upper: Point
    }

    struct Profile: Sendable {
        let number: Int
        let vertex: Double
        let stop: Bool
        let isImage: Bool
        let isStandaloneStop: Bool
        /// Surface through the reported clear aperture or, when unknown, its known edge.
        let points: [Point]
        let clearOpening: Opening?
        /// Surface and any radial shoulder up to the element edge.
        fileprivate(set) var rimPoints: [Point]

        var stopOpening: Opening? { stop ? clearOpening : nil }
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
        var placed = [PlacedSurface]()
        var objectVertex: Double?
        var imageVertex: Double?
        var vertex = 0.0
        var omissions = [String]()
        var unsupported = 0
        var missingApertures = 0
        var invalidShapes = 0
        var inconsistentRims = 0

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
            if let previous = placed.last {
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

            var profile: Profile?
            let supportsShape = ["", "STANDARD", "EVENASPH", "SPH", "CON", "ASP", "像面"]
                .contains(surface.kind.uppercased())
            if !supportsShape || surface.hasUnsupportedShape || surface.hasUnsupportedAperture {
                unsupported += 1
            } else if let aperture = surface.effectiveSemiDiameter ?? surface.mechanicalSemiDiameter {
                let standaloneStop = surface.stop && !Self.isGlass(surface.glass) && !Self.isMirror(surface.glass)
                    && (placed.last.map { !Self.isGlass($0.surface.glass) } ?? true)
                profile = Self.profile(surface, vertex: vertex, aperture: aperture, standaloneStop: standaloneStop)
                if profile == nil { invalidShapes += 1 }
                if let effective = surface.effectiveSemiDiameter, let mechanical = surface.mechanicalSemiDiameter,
                   (effective - mechanical) / effective > 1e-9 {
                    inconsistentRims += 1
                }
            } else {
                if !surface.isImage { missingApertures += 1 }
            }
            placed.append(PlacedSurface(surface: surface, profile: profile))
        }

        Self.completeRims(&placed)

        var profiles = [Profile]()
        var firstGlassProfileIndex: Int?
        var elements = [Element]()
        var omittedElements = 0
        var hasReachedGlass = false
        for position in placed.indices {
            let current = placed[position]
            if !current.surface.isImage, Self.isGlass(current.surface.glass) { hasReachedGlass = true }
            if let profile = current.profile {
                if firstGlassProfileIndex == nil, hasReachedGlass, !profile.isImage {
                    firstGlassProfileIndex = profiles.count
                }
                profiles.append(profile)
            }
            guard position > 0 else { continue }
            let previous = placed[position - 1]
            if Self.isGlass(previous.surface.glass) {
                if let front = previous.profile, let back = current.profile,
                   let element = Self.element(front: front, back: back, glass: previous.surface.glass) {
                    elements.append(element)
                } else { omittedElements += 1 }
            }
        }

        if unsupported > 0 { omissions.append("已略过 \(unsupported) 个含特殊面型或复杂口径的面。") }
        if missingApertures > 0 { omissions.append("已略过 \(missingApertures) 个缺少有效半口径的面。") }
        if invalidShapes > 0 { omissions.append("已略过 \(invalidShapes) 个曲率缺失或几何无效的面。") }
        if inconsistentRims > 0 { omissions.append("\(inconsistentRims) 个面的机械口径小于通光口径，轮廓按通光范围绘制。") }
        if omittedElements > 0 { omissions.append("\(omittedElements) 段玻璃因轮廓缺失、相交或厚度无效而未填充。") }
        if profiles.isEmpty { omissions.append("当前面表没有可绘制的截面轮廓。") }

        let lensProfiles = profiles[(firstGlassProfileIndex ?? 0)...]
        var lensBounds = Bounds()
        for profile in lensProfiles where !profile.isImage { lensBounds.include(profile) }

        let hideObject = objectVertex.map { firstGlassProfileIndex != nil || lensBounds.isDistant($0) } ?? false
        let imageProfile = profiles.last.flatMap { $0.isImage ? $0 : nil }
        let imageIsGlassBoundary = imageProfile.map { image in elements.contains { $0.back == image.number } } ?? false
        let hideImage = !imageIsGlassBoundary && ((imageVertex.map(lensBounds.isDistant) ?? false)
            || (imageProfile.map(lensBounds.isDisproportionatelyTall) ?? false))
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

    private struct PlacedSurface {
        let surface: OpticsDocument.Surface
        var profile: Profile?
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
            for point in profile.rimPoints {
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

        func isDisproportionatelyTall(_ profile: Profile) -> Bool {
            guard height > 0, let edge = profile.rimPoints.last else { return false }
            return edge.y / 3 > max(height, (high - low) / 2)
        }
    }

    private static func profile(_ surface: OpticsDocument.Surface, vertex: Double,
                                aperture: Double, standaloneStop: Bool) -> Profile? {
        let nominal = surface.semiDiameter ?? aperture
        let mechanical = surface.mechanicalSemiDiameter
        let figured = max(aperture, min(nominal, mechanical ?? nominal))
        guard let clearUpper = sample(surface, vertex: vertex, from: 0, to: aperture),
              let upper = clearUpper.last else { return nil }
        let clearPoints = reflected(clearUpper) + [Point(x: vertex, y: 0)] + clearUpper
        let figuredPoints: [Point]
        if figured > aperture {
            guard let margin = sample(surface, vertex: vertex, from: aperture, to: figured) else { return nil }
            figuredPoints = reflected(margin) + clearPoints + margin
        } else {
            figuredPoints = clearPoints
        }
        let opening = surface.effectiveSemiDiameter.map { _ in
            Opening(lower: Point(x: upper.x, y: -upper.y), upper: upper)
        }
        return Profile(number: surface.number, vertex: vertex, stop: surface.stop, isImage: surface.isImage,
                       isStandaloneStop: standaloneStop, points: clearPoints, clearOpening: opening,
                       rimPoints: extendRim(figuredPoints, to: mechanical ?? figured))
    }

    /// A glass interval with no mechanical edge uses the largest known radius of
    /// its contiguous glass group. Cemented intervals share one interface polygon.
    private static func completeRims(_ placed: inout [PlacedSurface]) {
        func joinsGlass(_ index: Int) -> Bool {
            index + 1 < placed.count && isGlass(placed[index].surface.glass)
                && placed[index].profile != nil && placed[index + 1].profile != nil
        }
        var index = 0
        while index < placed.count {
            guard joinsGlass(index) else {
                index += 1
                continue
            }
            let start = index
            repeat { index += 1 } while joinsGlass(index)
            let group = start...index
            if let radius = placed[group].compactMap({ $0.profile?.rimPoints.last?.y }).max() {
                for face in group where placed[face].surface.mechanicalSemiDiameter == nil {
                    if var profile = placed[face].profile {
                        profile.rimPoints = extendRim(profile.rimPoints, to: radius)
                        placed[face].profile = profile
                    }
                }
            }
            index += 1
        }
    }

    private static func extendRim(_ points: [Point], to radius: Double) -> [Point] {
        guard let lower = points.first, let upper = points.last, radius > upper.y else { return points }
        return [Point(x: lower.x, y: -radius)] + points + [Point(x: upper.x, y: radius)]
    }

    private static func reflected(_ upper: [Point]) -> [Point] {
        upper.reversed().map { Point(x: $0.x, y: -$0.y) }
    }

    private static func sample(_ surface: OpticsDocument.Surface, vertex: Double, from lower: Double,
                               to upper: Double) -> [Point]? {
        guard let radius = surface.radius, upper.isFinite, upper > lower else { return nil }
        let conic = surface.conic ?? 0
        let count = surface.evenAsphereCoefficients.isEmpty ? 24 : 64
        var points = [Point]()
        points.reserveCapacity(count)
        var previousHeight = lower
        for index in 1...count {
            let y = index == count ? upper : lower + (upper - lower) * (Double(index) / Double(count))
            guard y > previousHeight else { continue }
            // Rationalized sag equation, retaining the sign of the curvature.
            let relativeHeight = radius.isInfinite ? 0 : y / radius
            let squareRootArgument = 1 - ((1 + conic) * relativeHeight) * relativeHeight
            guard squareRootArgument >= -Double.ulpOfOne * 8 else { return nil }
            let sag = y * (relativeHeight / (1 + sqrt(max(0, squareRootArgument))))
            let x = vertex + sag + surface.evenAsphereSag(at: y)
            guard x.isFinite else { return nil }
            points.append(Point(x: x, y: y))
            previousHeight = y
        }
        return points
    }

    private static func isGlass(_ material: String) -> Bool {
        !["", "AIR", "VACUUM"].contains(material.uppercased()) && !isMirror(material)
    }

    private static func isMirror(_ material: String) -> Bool {
        ["MIRROR", "REFL", "REFLECT"].contains(material.uppercased())
    }

    private static func element(front: Profile, back: Profile, glass: String) -> Element? {
        guard front.vertex != back.vertex else { return nil }
        let increasing = front.vertex < back.vertex
        let frontUpper = front.rimPoints.dropFirst(front.rimPoints.count / 2)
        let backUpper = back.rimPoints.dropFirst(back.rimPoints.count / 2)
        guard doesNotCross(frontUpper, other: backUpper, onLeft: increasing),
              doesNotCross(backUpper, other: frontUpper, onLeft: !increasing) else { return nil }
        return Element(front: front.number, back: back.number, glass: glass,
                       outline: front.rimPoints + back.rimPoints.reversed())
    }

    /// Compare at every polyline joint. Beyond the shorter face, compare with
    /// the rim segment that connects its edge to the taller face's edge.
    private static func doesNotCross(_ face: ArraySlice<Point>, other: ArraySlice<Point>, onLeft: Bool) -> Bool {
        guard let edge = face.last else { return false }
        var segment = other.startIndex
        for point in face {
            while segment + 1 < other.endIndex, other[segment + 1].y <= point.y { segment += 1 }
            let start = other[segment]
            let otherX: Double
            if start.y == point.y {
                otherX = start.x
            } else if segment + 1 == other.endIndex && point.y == edge.y {
                otherX = edge.x
            } else {
                let end = segment + 1 < other.endIndex ? other[segment + 1] : edge
                let weight = (point.y - start.y) / (end.y - start.y)
                otherX = start.x == end.x ? start.x : (1 - weight) * start.x + weight * end.x
            }
            if onLeft ? point.x > otherX : point.x < otherX { return false }
        }
        return true
    }
}
