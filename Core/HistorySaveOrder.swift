import Foundation

/// The writer is serial, but a synchronous checkpoint can publish its result
/// on the main thread before an older, queued completion is delivered.
struct HistorySaveOrder {
    private var latest: UUID?

    mutating func submit() -> UUID {
        let id = UUID()
        latest = id
        return id
    }

    mutating func accept(_ id: UUID) -> Bool {
        guard latest == id else { return false }
        latest = nil
        return true
    }
}
