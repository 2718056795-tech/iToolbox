import Foundation

struct NetworkRate {
    let download: Double     // B/s
    let upload: Double
    let alert: Bool
}

struct NetworkCounter {
    let received: UInt32
    let sent: UInt32
    let generation: UInt64

    init(_ received: UInt32, _ sent: UInt32, generation: UInt64 = 0) {
        self.received = received
        self.sent = sent
        self.generation = generation
    }

    /// Count only physical interfaces. Tunnel, loopback, peer-to-peer and
    /// bridge counters can include the same packets at another layer.
    static func accepts(_ name: String) -> Bool {
        for prefix in ["en", "pdp_ip"] where name.hasPrefix(prefix) {
            let suffix = name.utf8.dropFirst(prefix.utf8.count)
            return !suffix.isEmpty && suffix.allSatisfy { (48...57).contains($0) }
        }
        return false
    }
}

struct NetworkMeter {
    private var lastTime: TimeInterval?
    private var previous = [String: NetworkCounter]()
    private var window = [(start: TimeInterval, end: TimeInterval, bytes: Double)]()
    private var lastAlert: TimeInterval?

    mutating func reset() {
        // Path changes clear readings, not the foreground alert cooldown.
        previous.removeAll()
        window.removeAll()
        lastTime = nil
    }

    /// Monotonic clock. New and reappearing interfaces need two samples.
    mutating func read(_ raw: [String: NetworkCounter], at time: TimeInterval) -> NetworkRate? {
        let current = raw.filter { NetworkCounter.accepts($0.key) }
        defer {
            previous = current
            lastTime = time
        }
        guard let start = lastTime, time > start, time - start <= 3 else {
            reset()
            return nil
        }

        var down = 0.0, up = 0.0
        var valid = false
        for (name, now) in current {
            guard let old = previous[name], now.generation == old.generation,
                  let received = delta(old.received, now.received),
                  let sent = delta(old.sent, now.sent) else { continue }
            valid = true
            down += received
            up += sent
        }
        guard valid else {
            window.removeAll()
            return nil
        }

        let cutoff = time - 10
        window.removeAll { $0.end <= cutoff }
        window.append((start, time, down + up))
        // Weight the partial oldest interval instead of losing an entire
        // sample when the foreground timer is a few milliseconds late.
        let burst = window.reduce(0.0) { total, interval in
            let fraction = (interval.end - max(cutoff, interval.start)) / (interval.end - interval.start)
            return total + interval.bytes * fraction
        } >= 50_000_000
        let alert = burst && (lastAlert.map { time - $0 >= 60 } ?? true)
        if alert { lastAlert = time }
        return NetworkRate(download: down / (time - start), upload: up / (time - start), alert: alert)
    }

    // Darwin if_data has 32-bit counters. Only bridge unambiguous boundary
    // crossings on an unchanged interface; reject other decreases as resets.
    private func delta(_ old: UInt32, _ new: UInt32) -> Double? {
        guard new >= old || (old >= 0xf000_0000 && new <= 0x0fff_ffff) else { return nil }
        return Double(new &- old)
    }
}
