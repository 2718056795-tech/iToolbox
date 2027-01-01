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
        // Read-only compatibility for archives written before 0.3.9.
        case levelDrop = "插电时电量下降"
    }
    let id: UUID
    let time: Date
    let kind: Kind
    let previous: Double?
    let value: Double?
    private(set) var levelSource: String? = nil
}

struct ChargeEntry: Identifiable, Codable {
    static let noteLimit = 80
    static let cableLimit = 60

    enum Load: String, Codable, CaseIterable {
        case unknown = "未标注"
        case light = "轻度使用"
        case medium = "中度使用"
        case heavy = "重度使用"
    }

    let id: UUID
    let start: Date
    var end: Date
    let initialTemperature: Double?
    var finalTemperature: Double?
    var identity: String?
    // Preserve prior on-disk fields for rollback. They stay nil and are
    // omitted by Codable for new sessions. No live sensor populates them.
    private var initialLevel: Int?
    private var finalLevel: Int?
    private var initialLevelSource: String?
    private var finalLevelSource: String?
    private var initialMatches: Set<String>?
    private var finalMatches: Set<String>?
    private var delayedLevelStart: Date?
    var note = ""
    var cable = ""
    var load = Load.unknown
    var input = InputMoments()
    private var storedEvents: [ChargeEvent] = []
    private var storedCount = 0

    private enum CodingKeys: String, CodingKey {
        case id, start, end, initialTemperature, finalTemperature, identity, note, cable, load, input
        case initialLevel, finalLevel, initialLevelSource, finalLevelSource
        case initialMatches, finalMatches, delayedLevelStart
        case storedEvents = "events", storedCount = "eventCount"
    }

    init(id: UUID, start: Date, end: Date, initialTemperature: Double?, finalTemperature: Double?,
         identity: String?) {
        self.id = id
        self.start = start
        self.end = end
        self.initialTemperature = initialTemperature
        self.finalTemperature = finalTemperature
        self.identity = identity
    }

    var duration: TimeInterval { end.timeIntervalSince(start) }
    var events: [ChargeEvent] { storedEvents.filter { $0.kind != .levelDrop } }
    var eventCount: Int {
        // Only the last 100 details were retained. Avoid counting old hidden
        // events whose type is no longer available in a truncated archive.
        if initialLevel != nil || storedEvents.contains(where: { $0.kind == .levelDrop }) {
            return events.count
        }
        return storedCount
    }

    var title: String {
        let label = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? (identity ?? "未识别品牌与型号") : "手动备注 · \(label)"
    }

    mutating func record(_ kind: ChargeEvent.Kind, at time: Date, from: Double? = nil, to: Double? = nil) {
        guard kind != .levelDrop else { return }
        storedCount += 1
        storedEvents.append(ChargeEvent(id: UUID(), time: time, kind: kind, previous: from, value: to))
        if storedEvents.count > 100 { storedEvents.removeFirst() }
    }
}

struct ChargeAnnotationInput {
    enum Field { case liveNote, note, cable }

    let field: Field
    let text: String
    let limit: Int
    let count: Int

    init(_ text: String, for field: Field) {
        self.field = field
        // Only the history editor strips surrounding whitespace before saving.
        self.text = field == .liveNote ? text : text.trimmingCharacters(in: .whitespacesAndNewlines)
        limit = field == .cable ? ChargeEntry.cableLimit : ChargeEntry.noteLimit
        count = self.text.count
    }

    var nearLimit: Bool { count >= limit - 10 }
    var exceedsLimit: Bool { count > limit }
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
            entry.note = String(note.prefix(ChargeEntry.noteLimit))
            entry.cable = String(cable.prefix(ChargeEntry.cableLimit))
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

    mutating func record(at time: Date, connected: Bool?, watts: Double?,
                         temperature: Double?, identity: String?, adapterKey: String?) {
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
        var entry = current ?? ChargeEntry(id: UUID(), start: time, end: time,
                                           initialTemperature: celsius,
                                           finalTemperature: celsius, identity: identity)
        if let identity { entry.identity = identity }
        entry.end = time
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
