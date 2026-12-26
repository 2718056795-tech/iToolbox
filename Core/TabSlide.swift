import Foundation

/// Positions are expressed in tab widths, with zero at the centre of the
/// first option. A finger may pick up the lens off-centre without a jump.
struct TabSlide: Equatable, Sendable {
    let count: Int
    let reversed: Bool
    private let offset: Double

    init(count: Int, selected: Int, start: Double, reversed: Bool) {
        self.count = max(count, 1)
        self.reversed = reversed
        let x = start.isFinite ? (reversed ? 1 - start : start) : 0
        let delta = x * Double(self.count) - 0.5 - Double(selected)
        offset = abs(delta) <= 0.5 ? delta : 0
    }

    func position(at fraction: Double) -> Double {
        let x = fraction.isFinite ? (reversed ? 1 - fraction : fraction) : 0
        return max(0, min(Double(count - 1), x * Double(count) - 0.5 - offset))
    }

    func target(at fraction: Double) -> Int {
        Int(position(at: fraction).rounded())
    }

    static func accepts(dx: Double, dy: Double) -> Bool {
        dx.isFinite && dy.isFinite && abs(dx) > abs(dy)
    }
}
