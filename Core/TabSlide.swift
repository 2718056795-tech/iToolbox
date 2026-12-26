import Foundation

/// Positions are expressed in tab widths, with zero at the centre of the
/// first option. A finger may pick up the lens off-centre without a jump.
struct TabSlide: Equatable, Sendable {
    let count: Int
    let reversed: Bool
    private let offset: Double
    private let startPosition: Double

    init(count: Int, selected: Int, start: Double, reversed: Bool) {
        self.count = max(count, 1)
        self.reversed = reversed
        let x = start.isFinite ? (reversed ? 1 - start : start) : 0
        let position = x * Double(self.count) - 0.5
        let delta = position - Double(selected)
        offset = abs(delta) <= 0.5 ? delta : 0
        startPosition = max(0, min(Double(self.count - 1), position - offset))
    }

    func position(at fraction: Double) -> Double {
        let x = fraction.isFinite ? (reversed ? 1 - fraction : fraction) : 0
        return max(0, min(Double(count - 1), x * Double(count) - 0.5 - offset))
    }

    func target(at fraction: Double) -> Int {
        Int(position(at: fraction).rounded())
    }

    /// Velocity is measured in physical control widths per second.
    func target(at fraction: Double, velocity: Double) -> Int {
        let position = position(at: fraction)
        let displacement = position - startPosition
        let speed = (reversed ? -velocity : velocity) * Double(count)
        guard fraction.isFinite, velocity.isFinite,
              abs(displacement) >= 0.18, abs(speed) >= 3,
              displacement.sign == speed.sign else {
            return Int(position.rounded())
        }

        // Project only part of one tab so momentum can cross a nearby midpoint.
        let lead = min(0.4, (abs(speed) - 2) * 0.12)
        let projected = position + (speed > 0 ? lead : -lead)
        return Int(max(0, min(Double(count - 1), projected.rounded())))
    }

    /// The selected tint moves continuously between the two nearest tabs.
    static func weight(for index: Int, at position: Double) -> Double {
        guard position.isFinite else { return 0 }
        let overlap = max(0, 1 - abs(position - Double(index)))
        return overlap * overlap * (3 - 2 * overlap)
    }

    static func accepts(dx: Double, dy: Double) -> Bool {
        dx.isFinite && dy.isFinite && abs(dx) > abs(dy)
    }
}
