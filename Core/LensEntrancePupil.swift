import Foundation

/// With Zemax ray aiming switched off, normalized pupil coordinates are
/// specified at the on-axis paraxial entrance pupil. The subsequent ray trace
/// still intersects the real surfaces and uses the nonlinear law of refraction.
struct LensEntrancePupil {
    typealias Face = LensRefraction.Face
    typealias Point = LensSection.Point
    let position: Double
    let radius: Double
    private let paraxialImageScale: Double

    init?(_ document: OpticsDocument, faces: [Face], stop: Int) {
        guard document.isZemax, document.rayAiming == .off,
              document.pupilDiameter != nil || document.fNumber != nil else { return nil }
        // Transfer [height, n * slope] to the stop and to the image.
        var a = 1.0, b = 0.0, c = 0.0, d = 1.0
        var position = 0.0
        for i in faces.indices.dropLast() {
            if i == stop {
                guard abs(a) > 1e-12 else { return nil }
                position = b / a
            }
            let face = faces[i]
            let power = (face.nOut - face.nIn) * face.axialCurvature
            c -= power * a
            d -= power * b
            let gap = (faces[i + 1].vertex - face.vertex) / face.nOut
            a += gap * c
            b += gap * d
        }
        let radius: Double
        if let diameter = document.pupilDiameter {
            radius = diameter / 2
        } else if let fNumber = document.fNumber, c != 0, faces.last?.nIn == 1 {
            radius = 0.5 / (abs(c) * fNumber)
        } else { return nil }
        guard radius.isFinite, radius > 0, position.isFinite else { return nil }
        self.position = position
        self.radius = radius
        self.paraxialImageScale = b - a * position
    }

    func chief(field: Double, kind: Int, faces: [Face], distance: Double?) -> Double? {
        if field == 0 { return 0 }
        switch kind {
        case 0:
            return abs(field) < 90 ? tan(field * .pi / 180) : nil
        case 1:
            guard let distance, distance + position != 0 else { return nil }
            return -field / (distance + position)
        case 2:
            guard abs(paraxialImageScale) > 1e-12 else { return nil }
            return field / paraxialImageScale
        case 3:
            return LensRefraction.solve(seed: 0, tolerance: 1e-10) { slope in
                let ray = shoot(0, chiefSlope: slope, faces: faces, distance: distance)
                return ray?.points.last.map { $0.y - field }
            }
        default: return nil
        }
    }

    func shoot(_ pupil: Double, chiefSlope: Double, faces: [Face], distance: Double?) -> LensTrace.Ray? {
        let offset = radius * pupil
        let initialSlope = chiefSlope + (distance.map { offset / ($0 + position) } ?? 0)
        let height = offset - initialSlope * position
        guard height.isFinite, initialSlope.isFinite else { return nil }
        var slope = initialSlope
        var point = Point(x: 0, y: height)
        var path = [Point]()
        path.reserveCapacity(faces.count)
        for (i, face) in faces.enumerated() {
            guard let hit = face.intersect(from: point, slope: slope, backwards: false,
                                           fromVertexPlane: i == 0) else { return nil }
            point = hit.position
            path.append(point)
            if face.surface.isImage { break }
            guard let out = face.refract(slope, at: hit, backwards: false) else { return nil }
            slope = out
        }
        return LensTrace.Ray(points: path, slope: initialSlope, pupil: pupil, isChief: pupil == 0)
    }
}
