import Foundation

enum NetworkFamily: String, Codable, CaseIterable {
    case v4 = "IPv4"
    case v6 = "IPv6"
}

struct NetworkExit: Codable, Equatable, Identifiable {
    let id: UUID
    let family: NetworkFamily
    let date: Date
    let ip: String
    let place: String
    let carrier: String

    init(_ family: NetworkFamily, ip: String, place: String, carrier: String, date: Date = Date()) {
        self.id = UUID()
        self.family = family
        self.date = date
        self.ip = ip
        self.place = place
        self.carrier = carrier
    }
}

struct NetworkExitHistory: Codable, Equatable {
    private(set) var entries = [NetworkExit]()

    // Record the initial observation, then actual changes only. Failure to
    // reach one address family doesn't mean its previous address changed.
    mutating func add(_ result: NetworkExit) {
        guard entries.first(where: { $0.family == result.family })?.ip != result.ip else { return }
        entries.insert(result, at: 0)
        entries = Array(entries.prefix(20))
    }
}

struct NetworkInterval {
    let start: TimeInterval
    let end: TimeInterval
    var milliseconds: Double { (end - start) * 1_000 }

    // A probe queued behind the entire transfer isn't evidence of loaded latency.
    func contains(_ probe: NetworkInterval) -> Bool {
        probe.start >= start && probe.end <= end && probe.end > probe.start
    }

    static func median(_ probes: [NetworkInterval]) -> Double? {
        let samples = probes.map(\.milliseconds).sorted()
        guard !samples.isEmpty else { return nil }
        return (samples[(samples.count - 1) / 2] + samples[samples.count / 2]) / 2
    }
}

struct NetworkStability {
    var successes = [NetworkInterval]()
    var failures = 0
    var skipped = 0
    private(set) var disconnections = 0
    private var online = true

    var checked: Int { successes.count + failures + skipped }

    mutating func pathChanged(available: Bool) {
        if online && !available { disconnections += 1 }
        online = available
    }
}
