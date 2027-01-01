/// One camera cover may create several scanners. Only the current one can
/// finish the cover, even if a previous delegate calls back after a retry.
struct BarcodeCameraSession {
    enum Problem: Equatable { case missingPurpose, unsupported, restricted, denied, noDecision, unavailable }
    enum Access: Equatable { case needsPermission, ready, blocked(Problem) }
    enum Phase: Equatable { case inactive, requesting, scanning(Int), blocked(Problem), finished }

    private(set) var phase = Phase.inactive
    private var generation = 0
    private enum Prompt { case initial, pending, returned }
    private var prompt = Prompt.initial

    /// Returns true only when the caller should present the system prompt.
    /// The prompt itself can deactivate and reactivate the scene.
    mutating func activate(_ access: Access, retry: Bool = false) -> Bool {
        guard phase != .finished else { return false }
        switch access {
        case .needsPermission:
            // A host can return from a prompt without changing the status,
            // including while inactive. Only an explicit retry may ask again.
            if prompt == .returned && !retry {
                phase = .blocked(.noDecision)
                return false
            }
            phase = .requesting
            guard prompt != .pending else { return false }
            prompt = .pending
            return true
        case .ready:
            if case .scanning = phase { return false }
            generation += 1
            phase = .scanning(generation)
        case .blocked(let problem):
            phase = .blocked(problem)
        }
        return false
    }

    mutating func permissionReturned(_ recheck: @autoclosure () -> Access) {
        guard prompt == .pending else { return }
        prompt = .returned
        guard phase == .requesting || phase == .blocked(.noDecision) else { return }
        _ = activate(recheck())
    }

    /// A missing callback must not leave the foreground cover spinning.
    /// Keep the in-flight flag until the original completion arrives: retry
    /// may recheck status but cannot queue a second system prompt.
    mutating func permissionWaitElapsed(_ recheck: @autoclosure () -> Access) {
        guard prompt == .pending, phase == .requesting else { return }
        let current = recheck()
        if current == .needsPermission { phase = .blocked(.noDecision) }
        else { _ = activate(current) }
    }

    mutating func suspend() {
        if phase != .finished { phase = .inactive }
    }

    mutating func finish(_ id: Int, failure: Problem? = nil) -> Bool {
        guard phase == .scanning(id) else { return false }
        phase = failure.map(Phase.blocked) ?? .finished
        return true
    }

    mutating func cancel() {
        phase = .finished
    }
}
