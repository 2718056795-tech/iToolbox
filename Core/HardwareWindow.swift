import Foundation

/// The hardware charts share a display timeline. Pauses cost just one tick on
/// this axis. The original timestamp is kept separately and is never rewritten.
struct HardwareWindow: Sendable {
    struct Sample: Codable, Equatable, Sendable {
        let date: Date
        let position: Date
        let temperature: Double?
        let watts: Double?
        let resumed: Bool
        let powerBreak: Bool
    }

    private struct Snapshot: Codable {
        let samples: [Sample]
        let pendingPowerBreak: Bool
    }

    static let duration: TimeInterval = 300
    private(set) var samples: [Sample] = []
    private(set) var temperature = Trace()
    private(set) var power = Trace()
    private(set) var paused = true
    private var pendingPowerBreak = false

    var end: Date { samples.last?.position ?? Date(timeIntervalSinceReferenceDate: 0) }
    var start: Date { end.addingTimeInterval(-Self.duration) }
    var resumes: [Date] { samples.dropFirst().filter(\.resumed).map(\.position) }

    init(saved: Data? = nil) {
        guard let saved, saved.count <= 131_072,
              let state = try? PropertyListDecoder().decode(Snapshot.self, from: saved),
              state.samples.count <= 301 else { return }
        // Rebuild the display axis from real intervals instead of trusting a stale cursor.
        for sample in state.samples {
            if sample.resumed { pause() }
            record(at: sample.date, temperature: sample.temperature, watts: sample.watts,
                   powerBreak: sample.powerBreak)
        }
        pendingPowerBreak = state.pendingPowerBreak
        pause()
    }

    func snapshot() -> Data? {
        try? PropertyListEncoder().encode(Snapshot(samples: samples, pendingPowerBreak: pendingPowerBreak))
    }

    mutating func pause() { paused = true }
    mutating func disconnect() { pendingPowerBreak = true }

    mutating func record(at date: Date, temperature celsius: Double?, watts input: Double?, powerBreak: Bool = false) {
        if powerBreak { disconnect() }
        let celsius = celsius.flatMap { $0.isFinite ? $0 : nil }
        let watts = input.flatMap { (0...240).contains($0) ? $0 : nil }
        guard (celsius != nil || watts != nil), date > .distantPast, date < .distantFuture else {
            pause()
            return
        }
        let elapsed = samples.last.map { date.timeIntervalSince($0.date) } ?? 0
        let resumed = !samples.isEmpty && (paused || elapsed <= 0 || elapsed > 3)
        // One tick per foreground read, preserving normal sampling delays.
        let position = end.addingTimeInterval(resumed ? 1 : max(1, elapsed))
        samples.append(Sample(date: date, position: position, temperature: celsius, watts: watts,
                              resumed: resumed, powerBreak: pendingPowerBreak))
        samples.removeAll { position.timeIntervalSince($0.position) > Self.duration }

        if pendingPowerBreak { power.interrupt() }
        pendingPowerBreak = false
        temperature.append(celsius, at: position)
        power.append(watts, at: position)
        paused = false
    }

    func selected(at position: Date?) -> Sample? {
        selectedIndex(at: position).map { samples[$0] }
    }

    /// The chart spans five minutes. The scrubber spans only real samples,
    /// including when there are just two or when one rail is missing.
    func selectedIndex(at position: Date?) -> Int? {
        guard let position, let first = samples.first,
              position >= first.position, position <= end else { return samples.indices.last }
        return samples.indices.min {
            abs(samples[$0].position.timeIntervalSince(position)) < abs(samples[$1].position.timeIntervalSince(position))
        }
    }

    func scrubPosition(_ index: Int) -> Date? {
        guard samples.indices.contains(index), index != samples.indices.last else { return nil }
        return samples[index].position
    }
}
