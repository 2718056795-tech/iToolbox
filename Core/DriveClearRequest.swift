import Foundation

/// Keep the alert's original selection without retaining any temporary files.
struct DriveClearRequest: Identifiable {
    enum Action { case reset, leave }

    let id = UUID()
    let action: Action
    private let unsaved: Set<UUID>

    init(_ action: Action, received: [UUID], saved: Set<UUID>) {
        self.action = action
        unsaved = Set(received).subtracting(saved)
    }

    var unsavedCount: Int { unsaved.count }

    // Saving or discarding an item is harmless. A new ID needs fresh consent,
    // even when the name and the number of unsaved items haven't changed.
    func covers(received: [UUID], saved: Set<UUID>) -> Bool {
        received.allSatisfy { saved.contains($0) || unsaved.contains($0) }
    }
}
