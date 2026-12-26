import Foundation

/// Selects a single adapter snapshot without combining fields from sources that
/// can update at different times during a connection change.
struct PowerSnapshotChoice {
    let details: [String: Any]
    let source: String

    init?(_ details: [String: Any]?, source: String) {
        guard let details, !details.isEmpty else { return nil }
        self.details = details
        self.source = source
    }

    static func connection(registry: Bool?, battery: Bool?) -> Bool? {
        // A stale affirmative flag must not undo a confirmed disconnect.
        guard registry != false, battery != false else { return false }
        return registry ?? battery
    }

    static func preferred(_ candidates: [Self?]) -> Self? {
        var choice: (snapshot: Self, reading: PowerReading)?
        for candidate in candidates.compactMap({ $0 }) {
            let reading = PowerReading(externalConnected: true, details: candidate.details)
            guard isMoreComplete(reading, than: choice?.reading ?? PowerReading()) else { continue }
            choice = (candidate, reading)
        }
        return choice?.snapshot
    }

    private enum Change {
        case missing, same, added, lostOrChanged
    }

    private static func change<T: Equatable>(_ old: T?, _ new: T?) -> Change {
        if old == nil { return new == nil ? .missing : .added }
        if old == new { return .same }
        return .lostOrChanged
    }

    private static func isMoreComplete(_ candidate: PowerReading, than current: PowerReading) -> Bool {
        let identity = [change(current.deviceName, candidate.deviceName),
                        change(current.manufacturer, candidate.manufacturer),
                        change(current.model, candidate.model),
                        change(current.serial, candidate.serial)]
        let electrical = [change(current.connection, candidate.connection),
                          change(current.contract, candidate.contract),
                          change(current.profiles.isEmpty ? nil : current.profiles,
                                 candidate.profiles.isEmpty ? nil : candidate.profiles),
                          change(current.selected, candidate.selected),
                          change(current.powerTier, candidate.powerTier),
                          change(current.reportedWatts, candidate.reportedWatts)]
        let fields = identity + electrical
        guard fields.contains(.added), !fields.contains(.lostOrChanged) else { return false }
        if !fields.contains(.same) { return true }

        let sameSerial = current.serial != nil && current.serial == candidate.serial
        let sameProduct = current.identity != nil && current.identity == candidate.identity
        if sameSerial || sameProduct { return true }
        // Equal Watts or a common PD contract cannot establish a product name.
        // Match the path and contract before accepting anonymous electrical data.
        return !identity.contains(.added) && current.connection != nil && current.contract != nil
    }
}
