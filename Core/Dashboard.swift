import Foundation

enum DashboardCard: String, CaseIterable, Identifiable, Codable {
    case power, adapter, heat
    var id: Self { self }
    var title: String {
        switch self {
        case .power: "充电功率"
        case .adapter: "充电头识别"
        case .heat: "硬件温度"
        }
    }
}

struct Layout: Codable, Equatable {
    var order = DashboardCard.allCases
    var hidden = Set<DashboardCard>()
    init() {}
    init(stored: String) {
        self = (try? JSONDecoder().decode(Self.self, from: Data(stored.utf8))) ?? Layout()
    }

    init(from decoder: Decoder) throws {
        // Validate the complete old or current layout before discarding the retired card.
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let names = try fields.decode([String].self, forKey: .order)
        let concealed = try fields.decode(Set<String>.self, forKey: .hidden)
        let keys = Set(names)
        let current = Set(DashboardCard.allCases.map(\.rawValue))
        guard names.count == keys.count, concealed.isSubset(of: keys),
              keys == current || keys == current.union(["network"]) else {
            throw DecodingError.dataCorruptedError(forKey: .order, in: fields,
                                                    debugDescription: "Invalid dashboard layout")
        }
        order = names.compactMap(DashboardCard.init(rawValue:))
        hidden = Set(concealed.compactMap(DashboardCard.init(rawValue:)))
    }
    var stored: String {
        String(decoding: (try? JSONEncoder().encode(self)) ?? Data(), as: UTF8.self)
    }
    var visible: [DashboardCard] { order.filter { !hidden.contains($0) } }
}

struct TracePoint: Identifiable {
    let id: Int
    let time: Date
    let segment: Int
    let value: Double
}

/// Keep missing values as gaps, even when just one sample was lost.
struct Trace {
    private(set) var points = [TracePoint]()
    private var sequence = 0
    private var segment = 0
    mutating func interrupt() { segment += 1 }
    mutating func append(_ value: Double?, at date: Date) {
        if let last = points.last {
            let gap = date.timeIntervalSince(last.time)
            if gap <= 0 { points.removeAll() }
            if gap > 3 { interrupt() }
        }
        points.removeAll { date.timeIntervalSince($0.time) > 300 }
        guard let value, value.isFinite else { interrupt(); return }
        sequence += 1
        points.append(TracePoint(id: sequence, time: date, segment: segment, value: value))
    }
}
