import Foundation

/// A percentage change is only meaningful over a continuous, sufficiently long
/// observation. The input-energy integrator never consumes this estimate.
struct DischargeInterval {
    private(set) var start: Date?
    private(set) var end: Date?
    private var initialLevel: Int?
    private var lastLevel: Int?

    var seconds: TimeInterval {
        guard let start, let end else { return 0 }
        return end.timeIntervalSince(start)
    }

    var points: Int {
        guard let initialLevel, let lastLevel else { return 0 }
        return initialLevel - lastLevel
    }

    mutating func observe(level: Int?, at time: Date) {
        guard let level, (0...100).contains(level) else {
            self = DischargeInterval()
            return
        }
        let interval = end.map { time.timeIntervalSince($0) } ?? 0
        if interval <= 0 || interval > HistoryBook.maximumGap || level > (lastLevel ?? level) {
            start = time
            initialLevel = level
        }
        end = time
        lastLevel = level
    }

    func estimatedWatts(capacityWh: Double) -> Double? {
        guard seconds >= 300, points >= 2, capacityWh.isFinite,
              capacityWh > 0, capacityWh <= 100 else { return nil }
        return capacityWh * Double(points) / 100 * 3600 / seconds
    }
}
