import Foundation

/// Input watts only. Trapezoids describe the line between consecutive readings.
/// Integrating its square as well gives a time-weighted standard deviation.
struct InputMoments: Codable {
    private(set) var seconds: TimeInterval = 0
    private(set) var peak: Double?
    private var joules: Double = 0
    private var secondMoment: Double = 0

    var wattHours: Double? { seconds > 0 ? joules / 3600 : nil }
    var mean: Double? { seconds > 0 ? joules / seconds : nil }
    var deviation: Double? {
        guard let mean else { return nil }
        return sqrt(max(0, secondMoment / seconds - mean * mean))
    }

    mutating func observe(_ watts: Double, previous: Double?, elapsed: TimeInterval) {
        peak = max(peak ?? watts, watts)
        guard let p = previous, elapsed > 0, elapsed <= HistoryBook.maximumGap else { return }
        seconds += elapsed
        joules += (p + watts) * elapsed / 2
        secondMoment += (p * p + p * watts + watts * watts) * elapsed / 3
    }
}

struct ChargeEvent: Identifiable, Codable {
    enum Kind: String, Codable {
        case disconnect = "连接中断"
        case powerDrop = "输入功率骤降"
        case levelDrop = "插电时电量下降"
    }
    let id: UUID
    let time: Date
    let kind: Kind
    let previous: Double?
    let value: Double?
    var levelSource: BatteryLevel.Source? = nil
}

struct ChargeEntry: Identifiable, Codable {
    enum Load: String, Codable, CaseIterable {
        case unknown = "未标注"
        case light = "轻度使用"
        case medium = "中度使用"
        case heavy = "重度使用"
    }

    let id: UUID
    let start: Date
    var end: Date
    var initialLevel: Int?
    var finalLevel: Int?
    let initialTemperature: Double?
    var finalTemperature: Double?
    var identity: String?
    // Older archives only used UIDevice. Keep the new fields optional so
    // those records and their events still decode without a migration.
    var initialLevelSource: BatteryLevel.Source? = nil
    var finalLevelSource: BatteryLevel.Source? = nil
    var initialMatches: Set<BatteryLevel.Source>? = nil
    var finalMatches: Set<BatteryLevel.Source>? = nil
    var delayedLevelStart: Date? = nil
    var note = ""
    var cable = ""
    var load = Load.unknown
    var input = InputMoments()
    private(set) var events: [ChargeEvent] = []
    private(set) var eventCount = 0

    var duration: TimeInterval { end.timeIntervalSince(start) }
    var initialBattery: BatteryLevel? {
        initialLevel.map { BatteryLevel(percent: $0, source: initialLevelSource ?? .device,
                                         matchingSources: initialMatches ?? []) }
    }
    var finalBattery: BatteryLevel? {
        finalLevel.map { BatteryLevel(percent: $0, source: finalLevelSource ?? .device,
                                       matchingSources: finalMatches ?? []) }
    }
    var levelSourceChanged: Bool {
        guard let initialBattery, let finalBattery else { return false }
        return initialBattery.matchingSources.isDisjoint(with: finalBattery.matchingSources)
    }
    var approximateLevels: Bool {
        initialBattery?.approximate == true || finalBattery?.approximate == true
    }
    var gain: Int? {
        guard let initialLevel, let finalLevel, !levelSourceChanged, delayedLevelStart != end else { return nil }
        return finalLevel - initialLevel
    }

    var title: String {
        let label = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? (identity ?? "未识别品牌与型号") : "手动备注 · \(label)"
    }

    mutating func record(_ kind: ChargeEvent.Kind, at time: Date, from: Double? = nil, to: Double? = nil,
                         levelSource: BatteryLevel.Source? = nil) {
        eventCount += 1
        events.append(ChargeEvent(id: UUID(), time: time, kind: kind, previous: from, value: to,
                                  levelSource: levelSource))
        if events.count > 100 { events.removeFirst() }
    }
}

/// Memory-only continuity data (in particular the opaque adapter key) never enters the archive.
struct HistoryBook {
    static let limit = 100
    static let maximumGap: TimeInterval = 3
    private(set) var current: ChargeEntry?
    private(set) var archive: [ChargeEntry]
    private var previousWatts: Double?
    private var lastKey: String?

    init(saved: [ChargeEntry] = []) {
        archive = Array(saved.prefix(Self.limit))
    }

    var snapshot: [ChargeEntry] {
        guard let current else { return archive }
        return [current] + archive.prefix(Self.limit - 1)
    }

    mutating func pause() {
        archive = snapshot
        current = nil
        lastKey = nil
        previousWatts = nil
    }

    mutating func annotate(id: UUID, note: String, cable: String, load: ChargeEntry.Load) {
        func update(_ entry: inout ChargeEntry) {
            entry.note = String(note.prefix(80))
            entry.cable = String(cable.prefix(60))
            entry.load = load
        }
        if var entry = current, entry.id == id {
            update(&entry)
            current = entry
        } else if let i = archive.firstIndex(where: { $0.id == id }) {
            update(&archive[i])
        }
    }

    mutating func delete(ids: Set<UUID>) {
        archive.removeAll { ids.contains($0.id) }
    }

    mutating func record(at time: Date, connected: Bool?, percent: Int?, watts: Double?,
                         temperature: Double?, identity: String?, adapterKey: String?,
                         levelSource: BatteryLevel.Source? = nil,
                         matchingSources: Set<BatteryLevel.Source> = []) {
        let level = percent.flatMap { (0...100).contains($0) ? $0 : nil }
        let matches = level == nil || matchingSources.count < 2 ? nil : matchingSources
        let celsius = temperature.flatMap { $0.isFinite ? $0 : nil }
        let elapsed = current.map { time.timeIntervalSince($0.end) } ?? 0
        if current != nil && (elapsed < 0 || elapsed > Self.maximumGap) { pause() }
        guard let connected else {
            pause()
            return
        }
        if !connected {
            if current != nil {
                current?.record(.disconnect, at: time)
                pause()
            }
            return
        }

        // Losing previously available identification is also a break. It can
        // be the first sample from an anonymous replacement with no PD menu.
        if (lastKey != nil && lastKey != adapterKey)
            || (current?.identity != nil && current?.identity != identity) {
            pause()
        }
        lastKey = adapterKey
        var entry = current ?? ChargeEntry(id: UUID(), start: time, end: time, initialLevel: nil,
                                           finalLevel: nil, initialTemperature: celsius,
                                           finalTemperature: celsius, identity: identity)
        if let identity { entry.identity = identity }
        // A missing or alternate source interrupts adjacent drop detection,
        // not the power interval or the first valid charge measurement.
        if let level, entry.initialLevel == nil {
            entry.initialLevel = level
            entry.initialLevelSource = levelSource
            entry.initialMatches = matches
            if time > entry.start { entry.delayedLevelStart = time }
        }
        if let before = entry.finalBattery, let level, level < before.percent {
            let shared = before.matchingSources.intersection(matchingSources.union([levelSource ?? .device]))
            if let agreed = [BatteryLevel.Source.powerd, .registry, .device].first(where: shared.contains) {
                entry.record(.levelDrop, at: time, from: Double(before.percent), to: Double(level),
                             levelSource: levelSource == nil && agreed == .device ? nil : agreed)
            }
        }
        entry.end = time
        entry.finalLevel = level
        entry.finalLevelSource = level == nil ? nil : levelSource
        entry.finalMatches = matches
        entry.finalTemperature = celsius

        let valid = watts.flatMap { (0...240).contains($0) ? $0 : nil }
        if let valid {
            if let p = previousWatts, elapsed > 0, p - valid >= 4, valid <= p / 2 {
                entry.record(.powerDrop, at: time, from: p, to: valid)
            }
            entry.input.observe(valid, previous: previousWatts, elapsed: elapsed)
        }
        previousWatts = valid
        current = entry
    }
}

/// Save the active interval as a closed session, never as a resumable adapter identity.
struct HistoryStorage {
    let file: URL

    func load() throws -> [ChargeEntry] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let records = try PropertyListDecoder().decode([ChargeEntry].self, from: Data(contentsOf: file))
        return Array(records.prefix(HistoryBook.limit))
    }

    func save(_ entries: [ChargeEntry]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(Array(entries.prefix(HistoryBook.limit)))
        #if os(iOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var url = file
        var metadata = URLResourceValues()
        metadata.isExcludedFromBackup = true
        try url.setResourceValues(metadata)
        #else
        try data.write(to: file, options: .atomic)
        #endif
    }
}
