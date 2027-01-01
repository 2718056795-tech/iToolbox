/// One Core NFC session, one selected tag, at most one submitted write.
/// No payload or tag identifier is stored here.
enum TagExchange {
    case idle, waiting, connecting, writing

    mutating func claimTag() -> Bool {
        guard self == .waiting else { return false }
        self = .connecting
        return true
    }

    mutating func submitWrite() -> Bool {
        guard self == .connecting else { return false }
        self = .writing
        return true
    }

    var uncertainIfInterrupted: Bool { self == .writing }
}
