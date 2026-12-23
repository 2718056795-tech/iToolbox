// Adapted from MiniWatts (PowerSnapshot.swift, SensorCatalog.swift),
// Copyright 2026 ZhaoHe Studio, Apache-2.0.
// iToolbox changes: explicit units, strict input/contract separation,
// no nameplate inference, transient serial, validated menus and thermal zones.
import Foundation
import CoreFoundation

struct PowerProfile: Equatable, Sendable {
    let index: Int?
    let millivolts: Int
    let milliamps: Int

    var volts: Double { Double(millivolts) / 1_000 }
    var amps: Double { Double(milliamps) / 1_000 }
    var watts: Double { volts * amps }

    init?(index: Int?, millivolts: Int?, milliamps: Int?) {
        // Reject all-bits-set placeholders and out-of-envelope values.
        guard let millivolts, (1...48_000).contains(millivolts),
              let milliamps, (1...5_000).contains(milliamps) else { return nil }
        self.index = index
        self.millivolts = millivolts
        self.milliamps = milliamps
    }
}

/// No dictionary or identifier beyond the allowlisted adapter fields escapes the parser.
struct PowerReading: Sendable {
    let externalConnected: Bool?
    let volts: Double?
    let amps: Double?
    let usbVolts: Double?
    let usbAmps: Double?
    let wirelessVolts: Double?
    let wirelessAmps: Double?
    let temperatures: [String: Double]
    let connection: String?
    let deviceName: String?
    let manufacturer: String?
    let model: String?
    // Local diagnostics only. Never include the serial in a key, history or report.
    let serial: String?
    let adapterSource: String?
    let powerTier: Int?
    // Raw Watts field only. This cannot establish the charger's total rating.
    let reportedWatts: Double?
    let profiles: [PowerProfile]
    let selected: PowerProfile?
    let contract: PowerProfile?
    let source: String?
    let hasAdapterAPI: Bool
    let hidServices: Int?

    var batteryCelsius: Double? { temperatures["电池"] }
    var watts: Double? {
        guard let volts, let amps else { return nil }
        let input = volts * amps
        return (0...240).contains(input) ? input : nil
    }
    var negotiatedWatts: Double? { contract?.watts }
    var advertisedWatts: Double? { profiles.map(\.watts).max() }
    var identity: String? {
        guard let manufacturer, let model else { return nil }
        return manufacturer + " · " + model
    }

    /// A change detector, never proof of identity. The active index may change
    /// without an unplug event. Identical anonymous chargers can share this key.
    var adapterKey: String? {
        guard identity != nil || !profiles.isEmpty else { return nil }
        let menu = profiles.map { "\($0.millivolts)/\($0.milliamps)" }.joined(separator: ",")
        return (identity ?? "") + "|" + menu
    }

    init(externalConnected: Bool? = nil, details: [String: Any]? = nil,
         sensors: [PowerSensor] = [], source: String? = nil,
         hasAdapterAPI: Bool = false, hidServices: Int? = nil) {
        self.externalConnected = externalConnected
        self.hasAdapterAPI = hasAdapterAPI
        self.hidServices = hidServices
        let supply = externalConnected == false ? nil : details
        self.source = supply == nil ? nil : source

        deviceName = Self.label(supply?["Name"]) ?? Self.label(supply?["Description"])
        manufacturer = Self.label(supply?["Manufacturer"])
        model = Self.label(supply?["Model"]) ?? Self.integer(supply?["Model"]).flatMap {
            $0 > 0 ? Self.label(String($0)) : nil
        }
        serial = Self.label(supply?["SerialString"])
        adapterSource = Self.label(supply?["Source"]) ?? Self.code(supply?["Source"]).map { String($0) }
        powerTier = Self.code(supply?["AdapterPowerTier"])
        if let value = supply?["Watts"] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
           value.doubleValue > 0, value.doubleValue < 65535 {
            reportedWatts = value.doubleValue
        } else {
            reportedWatts = nil
        }

        let menu = supply?["UsbHvcMenu"] as? [Any] ?? []
        let profiles = menu.compactMap { item -> PowerProfile? in
            guard let row = item as? [String: Any] else { return nil }
            return PowerProfile(index: Self.index(row["Index"]),
                                millivolts: Self.integer(row["MaxVoltage"]),
                                milliamps: Self.integer(row["MaxCurrent"]))
        }.sorted { ($0.millivolts, $0.milliamps) < ($1.millivolts, $1.milliamps) }
        self.profiles = profiles
        let active = Self.index(supply?["UsbHvcHvcIndex"])
        let matches = profiles.filter { active != nil && $0.index == active }
        selected = matches.count == 1 ? matches.first : nil
        // A selected PDO advertises maxima. A request can negotiate less.
        let current = Self.integer(supply?["Current"])
        let primary = Self.integer(supply?["Voltage"])
        let alternate = Self.integer(supply?["AdapterVoltage"])
        contract = PowerProfile(index: nil, millivolts: primary, milliamps: current)
            ?? PowerProfile(index: nil, millivolts: alternate, milliamps: current)

        let live = PowerSensor.merged(sensors)
        temperatures = PowerSensor.zones(live)
        let inputs = externalConnected == false ? [] : live
        usbVolts = PowerSensor.rail("VQ0u", .voltage, inputs)
        usbAmps = PowerSensor.rail("IQ0u", .current, inputs)
        wirelessVolts = PowerSensor.rail("VQ1u", .voltage, inputs)
        wirelessAmps = PowerSensor.rail("IQ1u", .current, inputs)
        let flag = Self.connectionFlag(supply?["IsWireless"])
        let wiredLive = usbVolts != nil
        let coilLive = wirelessVolts != nil
        let observed: Bool? = wiredLive == coilLive ? nil : coilLive
        let conflict = flag != nil && observed != nil && flag != observed
        switch conflict ? nil : (flag ?? observed) {
        case true:
            connection = "无线"
            volts = wirelessVolts
            amps = wirelessAmps
        case false:
            connection = "有线"
            volts = usbVolts
            amps = usbAmps
        case nil:
            // Conflicting or ambiguous rails remain visible for diagnostics only.
            connection = nil
            volts = nil
            amps = nil
        }
    }

    private static func label(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalid = ["", "0", "-", "—", "unknown", "n/a", "none", "null", "未知",
                       "65535", "0xffff", "0x0000", "0xffffffff", "4294967295", "-1", "(null)"]
        guard clean.count <= 100, !invalid.contains(clean.lowercased()),
              clean.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return clean
    }

    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Int(exactly: number.doubleValue)
    }

    private static func code(_ value: Any?) -> Int? {
        guard let code = integer(value), (0..<65535).contains(code) else { return nil }
        return code
    }

    // The registry can expose flags as booleans or numbers. Do not treat
    // unknown or sentinel values as true merely because they are nonzero.
    static func connectionFlag(_ value: Any?) -> Bool? {
        guard let flag = value as? NSNumber else { return nil }
        switch flag.doubleValue {
        case 0: return false
        case 1: return true
        default: return nil
        }
    }

    private static func index(_ value: Any?) -> Int? {
        guard let index = integer(value), (0...254).contains(index) else { return nil }
        return index
    }
}

struct PowerSensor: Sendable {
    enum Kind: Int, Sendable { case current = 2, voltage = 3, temperature = 5 }

    let key: String
    let name: String
    let kind: Kind
    let value: Double

    private struct ID: Hashable {
        let key: String
        let kind: Kind
    }

    /// iOS may publish duplicate services for one SMC key. Filter sentinels
    /// before averaging. Different sensors can have identical product names.
    static func merged(_ readings: [Self]) -> [Self] {
        let valid = readings.filter { sensor in
            guard sensor.value.isFinite else { return false }
            switch sensor.kind {
            case .voltage: return sensor.value > 0.5 && sensor.value <= 55
            case .current: return (0...10).contains(sensor.value)
            case .temperature:
                return (-10...85).contains(sensor.value) && sensor.value != 0
                    && !sensor.name.lowercased().contains("tcal")
            }
        }
        let keyed = Dictionary(grouping: valid.filter { !$0.key.isEmpty }) { ID(key: $0.key, kind: $0.kind) }
        return valid.filter { $0.key.isEmpty } + keyed.values.compactMap { group in
            guard let sensor = group.first else { return nil }
            let mean = group.reduce(0.0) { $0 + $1.value } / Double(group.count)
            return Self(key: sensor.key, name: sensor.name, kind: sensor.kind, value: mean)
        }
    }

    static func rail(_ key: String, _ kind: Kind, _ readings: [Self]) -> Double? {
        let exact = readings.filter { $0.kind == kind && $0.key == key }
        let matches = exact.isEmpty ? readings.filter {
            $0.kind == kind && $0.key.isEmpty &&
                $0.name.split(separator: " ").last?.lowercased() == key.lowercased()
        } : exact
        guard !matches.isEmpty else { return nil }
        return matches.reduce(0.0) { $0 + $1.value } / Double(matches.count)
    }

    /// Names are hints for grouping only. Ignore unrecognized sensors rather
    /// than place them on the diagram. Use the battery median and other maxima.
    static func zones(_ readings: [Self]) -> [String: Double] {
        var groups: [String: [Double]] = [:]
        for sensor in readings where sensor.kind == .temperature {
            let name = sensor.name.lowercased()
            let tokens = name.split { !$0.isLetter && !$0.isNumber }
            func has(_ prefixes: String...) -> Bool {
                tokens.contains { word in prefixes.contains { word.hasPrefix($0) } }
            }
            let zone: String
            if has("modem", "baseband", "wifi", "antenna", "cellular", "radio", "uwb") { zone = "射频" }
            else if has("cam") || name.contains("camera") { zone = "相机" }
            else if has("wlc", "coil", "magsafe", "wireless") { zone = "无线线圈" }
            else if has("charger", "chg", "tcpm", "vbus") { zone = "充电芯片" }
            else if has("batt", "gauge", "gas") || tokens.contains("cell") { zone = "电池" }
            else if has("display", "lcd", "oled", "backlight") { zone = "屏幕" }
            else if has("tdie", "soc", "cpu", "gpu", "pacc", "eacc", "isp", "ane") { zone = "芯片" }
            else if has("skin", "chassis", "enclosure", "case") { zone = "机身" }
            else { continue }
            groups[zone, default: []].append(sensor.value)
        }
        var result = groups.compactMapValues { $0.max() }
        if let cells = groups["电池"]?.sorted(), !cells.isEmpty {
            result["电池"] = (cells[(cells.count - 1) / 2] + cells[cells.count / 2]) / 2
        }
        return result
    }
}
