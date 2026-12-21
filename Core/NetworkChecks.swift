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
    let provider: String?

    init(_ family: NetworkFamily, ip: String, place: String, carrier: String, date: Date = Date(), provider: String? = nil) {
        self.id = UUID()
        self.family = family
        self.date = date
        self.ip = ip
        self.place = place
        self.carrier = carrier
        self.provider = provider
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
