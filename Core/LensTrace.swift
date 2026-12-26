import Foundation

/// Sampled meridional section. Compute once during import, never while dragging.
struct LensTrace: Sendable {
    struct Ray: Sendable {
        let points: [LensSection.Point]    // first non-object surface through the image
        let slope: Double                  // before the first surface
        let pupil: Double                  // normalized height at the chosen sampling plane
        let isChief: Bool
    }

    struct Fan: Sendable {
        let name: String
        let rays: [Ray]
    }

    let fans: [Fan]
    let wavelength: Double
    let notes: [String]
    let stopNumber: Int?
    var rayCount: Int { fans.reduce(0) { $0 + $1.rays.count } }

    init(_ document: OpticsDocument) {
        let primary = document.primaryWavelength ?? document.wavelengths[1]
        let wavelength = (primary ?? 587.5618) / 1000  // File reader normalizes both formats to nm.
        self.wavelength = wavelength
        var notes: [String] = []
        if primary == nil { notes.append("文件未给出参考波长，采用 d 线 587.56 nm。") }
        do {
            let system = try OpticalSystem(document, wavelength: wavelength, notes: &notes)
            stopNumber = system.faces[system.stop].surface.number
            fans = system.trace(document, notes: &notes)
            if fans.isEmpty {
                notes.insert("未找到能穿过镜组并到达像面的光线。请检查视场、光阑和口径。", at: 0)
            }
        } catch {
            stopNumber = nil
            fans = []
            notes.insert(error.localizedDescription, at: 0)
        }
        self.notes = notes
    }
}

private struct OpticalSystem {
    typealias Face = LensRefraction.Face
    typealias Point = LensSection.Point
    typealias Failure = OpticsDocument.Failure

    let faces: [Face]
    let stop: Int
    let stopRadius: Double
    let pupil: LensEntrancePupil?
    let objectDistance: Double? // nil for an object at infinity

    init(_ document: OpticsDocument, wavelength: Double, notes: inout [String]) throws {
        guard document.surfaces.count <= 512 else { throw Failure("面数超过 512，仅显示镜片轮廓。") }
        guard let object = document.surfaces.first, object.isObject, let distance = object.thickness,
              distance > 0, document.surfaces.last?.isImage == true else {
            throw Failure("缺少可用的物距或像面，无法确定光路。")
        }
        guard !object.changesCoordinates, ["", "AIR", "VACUUM"].contains(object.glass.uppercased()) else {
            throw Failure("暂不追迹偏心物面或非空气物方。")
        }
        objectDistance = distance.isFinite && (document.isZemax || distance < 1e10) ? distance : nil
        var faces = [Face]()
        var n = 1.0, vertex = 0.0
        var approximate = false, mismatch = false
        for surface in document.surfaces.dropFirst() {
            guard ["", "STANDARD", "EVENASPH", "SPH", "CON", "ASP", "像面"].contains(surface.kind.uppercased()),
                  surface.radius != nil, !surface.hasUnsupportedShape, !surface.hasUnsupportedAperture,
                  !surface.changesCoordinates, !surface.isObject, vertex.isFinite else {
                throw Failure("S\(surface.number) 的面型、坐标或孔径超出共轴追迹范围。")
            }
            let next: Double
            let material = surface.glass.uppercased()
            if surface.isImage || ["", "AIR", "VACUUM"].contains(material) {
                next = 1
            } else if ["MIRROR", "REFL", "REFLECT"].contains(material) {
                throw Failure("当前仅追迹共轴透射系统，S\(surface.number) 为反射面。")
            } else if !surface.isModelGlass,
                      let catalog = Self.lookup(material, catalogs: document.glassCatalogs, wavelength: wavelength) {
                next = catalog
                if let nd = surface.refractiveIndex, !mismatch,
                   let dLine = Self.lookup(material, catalogs: document.glassCatalogs, wavelength: 0.5875618),
                   abs(dLine - nd) > 0.001 {
                    mismatch = true
                }
            } else if let nd = surface.refractiveIndex, nd >= 1, nd <= 5 {
                next = Self.estimate(nd, abbe: surface.abbeNumber, wavelength: wavelength)
                approximate = true
            } else {
                throw Failure("S\(surface.number) 缺少可用的折射率。请核对玻璃牌号或在文件中保留 nd。")
            }
            guard next.isFinite, next >= 1, next <= 5 else {
                throw Failure("S\(surface.number) 的折射率超出支持范围。")
            }
            faces.append(Face(surface: surface, vertex: vertex, nIn: n, nOut: next))
            n = next
            if !surface.isImage {
                guard let gap = surface.thickness, gap.isFinite, gap >= 0 else {
                    throw Failure("S\(surface.number) 的面间距无效或光路折返，未继续追迹。")
                }
                vertex += gap
            }
        }
        guard faces.count >= 2, faces.dropLast().allSatisfy({ !$0.surface.isImage }),
              faces.filter({ $0.surface.stop }).count <= 1 else { throw Failure("无法确定唯一的镜组和光阑。") }
        let marked = faces.firstIndex { $0.surface.stop }
        let stop = marked ?? 0
        guard stop < faces.count - 1,
              let radius = faces[stop].surface.effectiveSemiDiameter
                ?? (stop == 0 ? document.pupilDiameter.map { $0 * 0.5 } : nil), radius > 0, radius.isFinite else {
            throw Failure("未提供可用的光阑半径，无法确定边缘光线。")
        }
        if marked == nil { notes.append("未指定光阑，按首面开口取样。") }
        if faces.dropLast().contains(where: { !$0.limitingRadius.isFinite && $0.nIn != $0.nOut }) {
            notes.append("部分折射面缺少口径数据，未判断这些面的遮拦。")
        }
        if approximate { notes.append("部分玻璃缺少色散系数，使用文件中的 nd 和可用的阿贝数估算。") }
        if mismatch { notes.append("部分牌号的目录 nd 与文件不同，采用离线目录的色散系数。") }
        self.faces = faces
        self.stop = stop
        stopRadius = radius
        pupil = LensEntrancePupil(document, faces: faces, stop: stop)
        if let pupil {
            let diameter = OpticsDocument.number(2 * pupil.radius)
            notes.append("光线瞄准已关闭，按主波长的近轴入瞳取样。入瞳直径 \(diameter) \(document.unit)。")
        } else if marked != nil {
            let mode: String
            switch document.rayAiming {
            case .paraxial: mode = "文件采用近轴光线瞄准。"
            case .real: mode = "文件采用实际光线瞄准。"
            case .off: mode = "近轴入瞳数据不足，改用光阑取样。"
            case nil: mode = ""
            }
            notes.append(mode + "按文件保存的光阑半径取样，逐面求交和折射。")
        }
    }

    private static func lookup(_ name: String, catalogs: [String], wavelength: Double) -> Double? {
        for catalog in catalogs {
            if let supplier = ["CDGM", "SCHOTT", "HOYA", "OHARA", "SUMITA", "HIKARI"]
                .first(where: { catalog.uppercased().hasPrefix($0) }),
               let n = OpticalGlass.index(named: name + "_" + supplier, wavelength: wavelength) { return n }
        }
        return OpticalGlass.index(named: name, wavelength: wavelength)
    }

    /// Two-term Cauchy approximation constrained by n_d and n_F − n_C.
    private static func estimate(_ nd: Double, abbe: Double?, wavelength: Double) -> Double {
        guard let abbe, abbe > 0, (0.38...0.78).contains(wavelength) else { return nd }
        func inverseSquare(_ l: Double) -> Double { 1 / (l * l) }
        let b = (nd - 1) / abbe / (inverseSquare(0.4861327) - inverseSquare(0.6562725))
        return nd + b * (inverseSquare(wavelength) - inverseSquare(0.5875618))
    }
}

private extension OpticalSystem {
    struct Entrance {
        let height: Double
        let slope: Double
    }

    /// Shoot from a specified point on the *real* stop, in both directions.
    /// This satisfies the stop constraint even with pupil aberration.
    func entrance(at origin: LensRefraction.Hit, slope: Double, record: inout [Point]?) -> Entrance? {
        var point = origin.position
        var m = slope
        for i in (0..<stop).reversed() {
            let face = faces[i]
            guard let hit = face.intersect(from: point, slope: m, backwards: true),
                  let refracted = face.refract(m, at: hit, backwards: true) else { return nil }
            point = hit.position
            m = refracted
            record?.append(point)
        }
        return Entrance(height: point.y - m * point.x, slope: m)
    }

    func exit(at origin: LensRefraction.Hit, slope: Double, record: inout [Point]?) -> Double? {
        var point = origin.position
        guard var m = faces[stop].refract(slope, at: origin, backwards: false) else { return nil }
        for i in (stop + 1)..<faces.count {
            let face = faces[i]
            guard let hit = face.intersect(from: point, slope: m, backwards: false) else { return nil }
            point = hit.position
            record?.append(point)
            if face.surface.isImage { return point.y }
            guard let refracted = face.refract(m, at: hit, backwards: false) else { return nil }
            m = refracted
        }
        return nil
    }

    func paraxialImage(slope: Double) -> Double {
        var y = 0.0, m = slope
        for i in stop..<(faces.count - 1) {
            let face = faces[i]
            m = (face.nIn * m - (face.nOut - face.nIn) * face.axialCurvature * y) / face.nOut
            y += (faces[i + 1].vertex - face.vertex) * m
        }
        return y
    }

    /// Recover the chief ray for angular, object-height and image-height fields.
    func chiefSlope(field: Double, kind: Int, center: LensRefraction.Hit) -> Double? {
        if field == 0 { return 0 }
        if kind == 2 {
            let scale = paraxialImage(slope: 1)
            guard scale.isFinite, abs(scale) > 1e-12 else { return nil }
            return field / scale
        }
        guard (0...3).contains(kind), kind != 0 || abs(field) < 90 else { return nil }
        return LensRefraction.solve(seed: 0, tolerance: 1e-10) { m in
            var discard: [Point]?
            if kind == 3 {
                return exit(at: center, slope: m, record: &discard).map { $0 - field }
            }
            guard let e = entrance(at: center, slope: m, record: &discard) else { return nil }
            if kind == 0 { return e.slope - tan(field * .pi / 180) }
            guard let distance = objectDistance else { return nil }
            return e.slope - (e.height - field) / distance
        }
    }

    func ray(pupil: Double, reference: Entrance, seed: Double, chief: Bool) -> LensTrace.Ray? {
        guard abs(pupil) <= 1, let origin = faces[stop].hit(at: pupil * stopRadius) else { return nil }
        let slope: Double
        if pupil == 0 { slope = seed }
        else {
            // Match the same object point for finite conjugates or direction at infinity.
            let result = LensRefraction.solve(seed: seed, tolerance: 1e-11) { trial in
                var discard: [Point]?
                guard let e = entrance(at: origin, slope: trial, record: &discard) else { return nil }
                let correction = objectDistance.map { (e.height - reference.height) / $0 } ?? 0
                return e.slope - reference.slope - correction
            }
            guard let result else { return nil }
            slope = result
        }
        var path: [Point]? = []
        guard let e = entrance(at: origin, slope: slope, record: &path) else { return nil }
        path?.reverse()
        path?.append(origin.position)
        guard exit(at: origin, slope: slope, record: &path) != nil, let path else { return nil }
        return LensTrace.Ray(points: path, slope: e.slope, pupil: pupil, isChief: chief)
    }

    /// Build rays for a single field. Center and margins share the object point.
    func source(field: Double, kind: Int, center: LensRefraction.Hit) -> ((Double) -> LensTrace.Ray?)? {
        if let pupil {
            guard let chief = pupil.chief(field: field, kind: kind, faces: faces, distance: objectDistance) else { return nil }
            return { p in pupil.shoot(p, chiefSlope: chief, faces: faces, distance: objectDistance) }
        }
        var discard: [Point]?
        guard let seed = chiefSlope(field: field, kind: kind, center: center),
              let reference = entrance(at: center, slope: seed, record: &discard) else { return nil }
        return { p in ray(pupil: p, reference: reference, seed: seed, chief: p == 0) }
    }

    func obstruction(_ ray: LensTrace.Ray?) -> Double {
        guard let ray, let first = ray.points.first, ray.points.count == faces.count else { return .infinity }
        if let distance = objectDistance, first.x < -distance { return .infinity }
        var relative = 0.0
        for (face, point) in zip(faces, ray.points) {
            relative = max(relative, abs(point.y) / face.limitingRadius)
        }
        return relative
    }

    /// If the chief ray is obscured, the transmitted slice of a decentered
    /// field may be much narrower than a uniform pupil grid. Look for its
    /// interior first, then bracket and refine each transmitted edge.
    func transmitted(through shoot: (Double) -> LensTrace.Ray?, shift: Double, scale: Double,
                     clipped: inout Bool) -> [LensTrace.Ray] {
        let bound = 1.0 + 1e-8
        let low = max(-1, shift - scale), high = min(1, shift + scale)
        var middle = shoot(shift)
        if obstruction(middle) > bound {
            clipped = true
            var a = low, b = high
            var best = Double.infinity
            middle = nil
            for _ in 0..<30 {
                guard !Task.isCancelled else { return [] }
                let x = a + (b - a) / 3, y = b - (b - a) / 3
                let left = shoot(x), right = shoot(y)
                let d1 = obstruction(left), d2 = obstruction(right)
                if d1 < best { middle = left; best = d1 }
                if d2 < best { middle = right; best = d2 }
                if d1 == d2 { a = x; b = y }
                else if d1 < d2 { b = y }
                else { a = x }
            }
            if best > bound { middle = nil }
        }
        var rays = middle.map { [$0] } ?? []
        for target in [low, high] where target != middle?.pupil {
            if let edge = shoot(target), obstruction(edge) <= bound {
                rays.append(edge)
                continue
            }
            clipped = true
            guard let middle else { continue }
            var inner = middle.pupil, outer = target, best: LensTrace.Ray?
            for _ in 0..<16 {
                guard !Task.isCancelled else { return [] }
                let p = (inner + outer) * 0.5
                if let trial = shoot(p), obstruction(trial) <= bound {
                    inner = p
                    best = trial
                } else { outer = p }
            }
            if let best, abs(best.pupil - middle.pupil) > 1e-6 { rays.append(best) }
        }
        return rays
    }


    func trace(_ document: OpticsDocument, notes: inout [String]) -> [LensTrace.Fan] {
        guard let center = faces[stop].hit(at: 0) else { return [] }
        let fields = document.yFields.isEmpty ? Array(repeating: 0.0, count: max(1, document.xFields.count)) : document.yFields
        let kind = document.fieldType ?? 0
        var fans: [LensTrace.Fan] = []
        var skipped = false, clipped = false
        let limit = 12
        let indices = fields.count <= limit ? Array(fields.indices) :
            (0..<limit).map { $0 * (fields.count - 1) / (limit - 1) }
        if fields.count > limit { notes.append("视场较多，按原顺序均匀选取 \(limit) 个。") }
        if document.yFields.isEmpty { notes.append("没有 Y 视场数据，仅追迹轴上光束。") }
        for i in indices {
            if Task.isCancelled { return [] }
            func value(_ list: [Double]) -> Double { list.indices.contains(i) ? list[i] : 0 }
            let field = fields[i]
            let shift = value(document.vdy)
            let scale = 1 - value(document.vcy)
            guard value(document.xFields) == 0, value(document.vdx) == 0, value(document.vignetteAngles) == 0,
                  abs(shift) <= 1, scale > 0, scale.isFinite,
                  let shoot = source(field: field, kind: kind, center: center) else {
                skipped = true
                continue
            }
            let name: String
            if field == 0 { name = "轴上" }
            else {
                let label = [0: "视场角", 1: "物高", 2: "近轴像高", 3: "实际像高"][kind] ?? "视场"
                let unit = kind == 0 ? "°" : " " + document.unit
                name = label + " " + OpticsDocument.number(field) + unit
            }
            let rays = transmitted(through: shoot, shift: shift, scale: scale, clipped: &clipped)
            if rays.isEmpty { skipped = true }
            else { fans.append(LensTrace.Fan(name: name, rays: rays)) }
        }
        if skipped { notes.append("部分视场不在子午截面内或无法求解，已省略。") }
        if clipped { notes.append("部分光线未通过，已在可通光范围内重新取样。") }
        return fans
    }
}

extension LensTrace {
    func objectHeight(at vertex: Double?) -> Double {
        guard let vertex else { return 0 }
        var height = 0.0
        for fan in fans {
            for ray in fan.rays {
                guard let first = ray.points.first else { continue }
                let y = first.y + ray.slope * (vertex - first.x)
                if y.isFinite { height = max(height, abs(y)) }
            }
        }
        return height
    }
}
