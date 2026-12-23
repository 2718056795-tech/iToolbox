import Foundation

struct TracePoint: Identifiable {
    let id: Int
    let time: Date
    let segment: Int
    let value: Double
}

/// Keep missing values as gaps, even when just one sample was lost.
struct Trace {
    private(set) var points = [TracePoint]()
    private var sequence = 0
    private var segment = 0
    mutating func interrupt() { segment += 1 }
    mutating func append(_ value: Double?, at date: Date) {
        if let last = points.last {
            let gap = date.timeIntervalSince(last.time)
            if gap <= 0 { points.removeAll() }
            if gap > 3 { interrupt() }
        }
        points.removeAll { date.timeIntervalSince($0.time) > 300 }
        guard let value, value.isFinite else { interrupt(); return }
        sequence += 1
        points.append(TracePoint(id: sequence, time: date, segment: segment, value: value))
    }
}
