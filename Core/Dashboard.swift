import Foundation

enum DashboardCard: String, CaseIterable, Identifiable, Codable {
    case power, adapter, network, heat
    var id: Self { self }
    var title: String {
        switch self {
        case .power: "充电功率"
        case .adapter: "充电头识别"
        case .network: "实时网速"
        case .heat: "硬件温度"
        }
    }
}

struct Layout: Codable, Equatable {
    var order = DashboardCard.allCases
    var hidden = Set<DashboardCard>()
    init() {}
    init(stored: String) {
        guard let saved = try? JSONDecoder().decode(Self.self, from: Data(stored.utf8)),
              saved.order.count == DashboardCard.allCases.count,
              Set(saved.order) == Set(DashboardCard.allCases) else { return }
        self = saved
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
