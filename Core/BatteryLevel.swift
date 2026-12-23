import Foundation

/// Resolve a single, fresh measurement of the phone's displayed charge. Raw
/// cell charge and battery health use different units and are never combined.
struct BatteryLevel: Equatable, Sendable {
    enum Source: String, Codable, Sendable {
        case powerd, registry, device

        // When ImprecisePowerData is enabled, iOS can return a multiple of
        // five (minimum 1). Even a registry value on the same grid does
        // not prove that the phone is exactly there.
        func approximate(_ percent: Int) -> Bool {
            percent == 1 || (percent > 0 && percent.isMultiple(of: 5))
        }

        var name: String {
            switch self {
            case .powerd: return "系统电源服务"
            case .registry: return "内置电池"
            case .device: return "系统设备接口"
            }
        }
    }

    let percent: Int
    let source: Source
    // An exact tie is also a measurement by each of the other interfaces.
    // This allows comparison across a tie at e.g. 69 → 70 → 71, without
    // ever comparing endpoints from unrelated sources.
    let matchingSources: Set<Source>

    init(percent: Int, source: Source, matchingSources: Set<Source> = []) {
        self.percent = percent
        self.source = source
        self.matchingSources = matchingSources.union([source])
    }

    var approximate: Bool { source.approximate(percent) }
    var text: String { (approximate ? "约 " : "") + "\(percent)%" }

    private static func capacity(_ value: Any?, maximum: Any?) -> Int? {
        guard maximum == nil || PowerReading.integer(maximum) == 100,
              let percent = PowerReading.integer(value), (0...100).contains(percent) else { return nil }
        return percent
    }

    private static func internalBattery(_ sources: [[String: Any]]) -> Int? {
        // Unsupported or expired sources must never let an accessory's
        // battery replace the phone's. A lone untyped source is allowed only
        // when there is no contradictory type or connection information.
        let levels = Set(sources.compactMap { fields -> Int? in
            let type = fields["Type"], transport = fields["Transport Type"]
            guard fields["Is Present"] == nil || PowerReading.connectionFlag(fields["Is Present"]) == true,
                  type == nil || (type as? String) == "InternalBattery",
                  transport == nil || (transport as? String) == "Internal",
                  type != nil || transport != nil || sources.count == 1 else { return nil }
            return capacity(fields["Current Capacity"], maximum: fields["Max Capacity"])
        })
        return levels.count == 1 ? levels.first : nil
    }

    static func resolve(sources: [[String: Any]], registry: [String: Any]?, device: Float) -> Self? {
        let service = internalBattery(sources)
        let installed = registry?["BatteryInstalled"]
        let native = installed == nil || PowerReading.connectionFlag(installed) == true
            ? capacity(registry?["CurrentCapacity"], maximum: registry?["MaxCapacity"]) : nil
        let fallback = device.isFinite && (0...1).contains(device) ? Int((device * 100).rounded()) : nil
        let readings: [(Source, Int?)] = [(.powerd, service), (.registry, native), (.device, fallback)]
        guard let (primary, value) = readings.first(where: { $0.1 != nil }), let value else { return nil }
        var selected = (primary, value)
        if primary.approximate(value) {
            for (source, percent) in readings {
                guard let percent, !source.approximate(percent), coarseBand(percent) == value else { continue }
                selected = (source, percent)
                break
            }
        }
        let matching = Set(readings.compactMap { $0.1 == selected.1 ? $0.0 : nil })
        return Self(percent: selected.1, source: selected.0, matchingSources: matching)
    }
}
