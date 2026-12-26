import Foundation

/// A meridional ray uses the optical axis as x, with positive y above the axis.
/// Slopes always refer to the +x direction, including while solving backwards.
struct LensRefraction {
    typealias Point = LensSection.Point

    struct Hit {
        let position: Point
        let derivative: Double
    }

    struct Face {
        let surface: OpticsDocument.Surface
        let vertex: Double
        let nIn: Double
        let nOut: Double

        var axialCurvature: Double {
            1 / (surface.radius ?? .infinity) + 2 * (surface.evenAsphereCoefficients.first ?? 0)
        }

        func hit(at y: Double) -> Hit? {
            guard let radius = surface.radius, radius != 0, y.isFinite else { return nil }
            let u = y / radius
            let root = sqrt(1 - (1 + (surface.conic ?? 0)) * u * u)
            guard root > 0 else { return nil }
            let sag = y * (u / (1 + root)) + surface.evenAsphereSag(at: y)
            let derivative = u / root + surface.evenAsphereSlope(at: y)
            let x = vertex + sag
            guard x.isFinite, derivative.isFinite else { return nil }
            return Hit(position: Point(x: x, y: y), derivative: derivative)
        }

        /// Solve z = sag(h + slope*z) on the vertex branch. Use the rationalized
        /// conic root as the starting point for a polynomial asphere.
        func intersect(from p: Point, slope: Double, backwards: Bool, fromVertexPlane: Bool = false) -> Hit? {
            guard let radius = surface.radius, radius != 0 else { return nil }
            let h = p.y + (vertex - p.x) * slope
            let u = h / radius
            let b = 1 - slope * u
            let discriminant = b * b - (1 + (surface.conic ?? 0) + slope * slope) * u * u
            var y = h
            if discriminant > 0, b + sqrt(discriminant) > 0 {
                y += slope * h * (u / (b + sqrt(discriminant)))
            } else if surface.evenAsphereCoefficients.isEmpty {
                return nil
            }
            for _ in 0..<14 {
                guard let result = hit(at: y) else { return nil }
                let dx = result.position.x - p.x
                let error = y - (p.y + slope * dx)
                let jacobian = 1 - result.derivative * slope
                guard jacobian > 1e-10, error.isFinite else { return nil }
                if abs(error) <= 1e-10 * max(1, abs(y), abs(h)) {
                    guard fromVertexPlane || (backwards ? -dx : dx) >= -1e-9 * max(1, abs(vertex)) else { return nil }
                    return result
                }
                y -= error / jacobian
            }
            return nil
        }

        /// n₁ sin θ₁ = n₂ sin θ₂ relative to the local surface normal.
        func refract(_ slope: Double, at hit: Hit, backwards: Bool) -> Double? {
            let normal = -atan(hit.derivative)
            let incident = atan(slope) - normal
            guard abs(incident) < .pi / 2 else { return nil }
            if nIn == nOut { return slope }
            let sine = (backwards ? nOut / nIn : nIn / nOut) * sin(incident)
            guard abs(sine) < 1 else { return nil } // Total internal reflection.
            let transmitted = normal + asin(sine)
            guard abs(transmitted) < .pi / 2 else { return nil }
            return tan(transmitted)
        }

        var limitingRadius: Double {
            min(surface.effectiveSemiDiameter ?? .infinity, surface.mechanicalSemiDiameter ?? .infinity)
        }
    }

    /// Damped one-dimensional shooting. No unconverged ray is used for display.
    static func solve(seed: Double, tolerance: Double, _ residual: (Double) -> Double?) -> Double? {
        var slope = seed
        for _ in 0..<20 {
            guard let r = residual(slope), r.isFinite, !Task.isCancelled else { return nil }
            if abs(r) <= tolerance { return slope }
            let step = 1e-6 * max(1, abs(slope))
            let derivative: Double
            if let next = residual(slope + step) {
                derivative = (next - r) / step
            } else if let prior = residual(slope - step) {
                derivative = (r - prior) / step
            } else { return nil }
            guard derivative.isFinite, abs(derivative) > 1e-14 else { return nil }
            var move = r / derivative
            var reduced = false
            for _ in 0..<10 {
                let trial = slope - move
                if trial.isFinite, let candidate = residual(trial), abs(candidate) < abs(r) {
                    slope = trial
                    reduced = true
                    break
                }
                move *= 0.5
            }
            if !reduced { return nil }
        }
        return nil
    }
}

private extension OpticsDocument.Surface {
    func evenAsphereSlope(at y: Double) -> Double {
        guard !evenAsphereCoefficients.isEmpty else { return 0 }
        var sum = 0.0
        for i in evenAsphereCoefficients.indices.reversed() {
            sum = sum * y * y + Double(2 * (i + 1)) * evenAsphereCoefficients[i]
        }
        return sum * y
    }
}
