// Adapted from MiniWatts (IOKitBattery.swift, HIDSensors.swift),
// Copyright 2026 ZhaoHe Studio, Apache-2.0. HID technique: Greg Wilson, MIT.
// iToolbox changes: optional independent readers, selected sensors only,
// explicit simulator fallback, and no export of raw property dictionaries.
import Foundation
import Darwin

/// Use one instance on a serial worker. The process must share one HID client.
final class PowerReader {
    private typealias CopyDetails = @convention(c) () -> Unmanaged<CFDictionary>?
    private let copyDetails: CopyDetails?
    private let levels = PowerSources()
    private let registry: PowerRegistry?
    private let hid: PowerSensors?
    private var previousConnection: Bool?
    private var readsSinceScan = 0

    init() {
        copyDetails = PowerLibrary.symbol("IOPSCopyExternalPowerAdapterDetails", CopyDetails.self)
        registry = PowerRegistry()
        hid = PowerSensors()
    }

    func read(fallbackConnected: Bool?, deviceLevel: Float = -1) -> PowerReading {
        #if DEBUG && targetEnvironment(simulator)
        if Bundle.main.bundleIdentifier?.hasSuffix(".picker") == true,
           ProcessInfo.processInfo.arguments.contains("-itb-level-fixture") {
            let coarse = ProcessInfo.processInfo.arguments.contains("-itb-coarse-fixture")
            let level = BatteryLevel.resolve(sources: [["Type": "InternalBattery", "Current Capacity": 70]],
                                             registry: coarse ? nil : ["CurrentCapacity": 68], device: 0.70)
            return PowerReading(level: level)
        }
        #endif
        let values = registry?.read()
        let connected = PowerReading.connectionFlag(values?["ExternalConnected"]) ?? fallbackConnected
        if readsSinceScan == 0 || connected != previousConnection {
            hid?.scan()
            readsSinceScan = 0
        }
        readsSinceScan = (readsSinceScan + 1) % 10
        previousConnection = connected

        // Always take a fresh snapshot. Never retain identity across samples.
        var details: [String: Any]?
        var source: String?
        if connected != false {
            if let current = copyDetails?()?.takeRetainedValue() as? [String: Any], !current.isEmpty {
                details = current
                source = "powerd · IOPSCopyExternalPowerAdapterDetails"
            } else {
                for key in ["AdapterDetails", "AppleRawAdapterDetails"] {
                    if let current = values?[key] as? [String: Any], !current.isEmpty {
                        details = current
                        source = "IOPMPowerSource · " + key
                        break
                    }
                }
            }
        }
        let level = BatteryLevel.resolve(sources: levels?.snapshot() ?? [], registry: values, device: deviceLevel)
        return PowerReading(externalConnected: connected, details: details, sensors: hid?.read() ?? [],
                            source: source, hasAdapterAPI: copyDetails != nil,
                            hidServices: hid?.serviceCount, level: level)
    }
}

private enum PowerLibrary {
    // Keep the handle open for the lifetime of the function pointers.
    static let handle: UnsafeMutableRawPointer? = {
        #if targetEnvironment(simulator)
        return nil
        #else
        return dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
        #endif
    }()

    static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        guard let handle, let address = dlsym(handle, name) else { return nil }
        return unsafeBitCast(address, to: type)
    }
}

// The registry is frequently filtered on a sandboxed iPhone. Resolve the
// ordinary power source functions independently of adapter and HID access.
private struct PowerSources {
    private typealias Info = @convention(c) () -> Unmanaged<CFTypeRef>?
    private typealias List = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias Description = @convention(c) (CFTypeRef, CFTypeRef) -> Unmanaged<CFDictionary>?
    private let info: Info
    private let list: List
    private let description: Description

    init?() {
        guard let info = PowerLibrary.symbol("IOPSCopyPowerSourcesInfo", Info.self),
              let list = PowerLibrary.symbol("IOPSCopyPowerSourcesList", List.self),
              let description = PowerLibrary.symbol("IOPSGetPowerSourceDescription", Description.self)
        else { return nil }
        self.info = info
        self.list = list
        self.description = description
    }

    func snapshot() -> [[String: Any]] {
        guard let blob = info()?.takeRetainedValue(),
              let items = list(blob)?.takeRetainedValue() as? [CFTypeRef] else { return [] }
        // Descriptions are borrowed. Preserve missing entries so the parser
        // can distinguish one untyped source from a failed multi-source read.
        return items.map { item in
            (description(blob, item)?.takeUnretainedValue() as? [String: Any]) ?? [:]
        }
    }
}

private struct PowerRegistry {
    private typealias Match = @convention(c) (UnsafePointer<CChar>) -> Unmanaged<CFDictionary>?
    private typealias Service = @convention(c) (mach_port_t, CFDictionary?) -> UInt32
    private typealias Properties = @convention(c) (
        UInt32, UnsafeMutablePointer<Unmanaged<CFDictionary>?>?, CFAllocator?, UInt32
    ) -> kern_return_t
    private typealias Release = @convention(c) (UInt32) -> kern_return_t

    private let match: Match
    private let service: Service
    private let properties: Properties
    private let release: Release

    init?() {
        guard let match = PowerLibrary.symbol("IOServiceMatching", Match.self),
              let service = PowerLibrary.symbol("IOServiceGetMatchingService", Service.self),
              let properties = PowerLibrary.symbol("IORegistryEntryCreateCFProperties", Properties.self),
              let release = PowerLibrary.symbol("IOObjectRelease", Release.self) else { return nil }
        self.match = match
        self.service = service
        self.properties = properties
        self.release = release
    }

    func read() -> [String: Any]? {
        guard let filter = match("IOPMPowerSource") else { return nil }
        // IOServiceGetMatchingService consumes the retained matching dictionary.
        let port = service(0, filter.takeUnretainedValue())
        guard port != 0 else { return nil }
        defer { _ = release(port) }

        var result: Unmanaged<CFDictionary>?
        guard properties(port, &result, kCFAllocatorDefault, 0) == KERN_SUCCESS else { return nil }
        return result?.takeRetainedValue() as? [String: Any]
    }
}

private final class PowerSensors {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias Match = @convention(c) (CFTypeRef, CFDictionary?) -> Void
    private typealias Services = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias Property = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias Event = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    private typealias Value = @convention(c) (CFTypeRef, Int32) -> Double

    private let client: CFTypeRef
    private let match: Match
    private let copyServices: Services
    private let copyProperty: Property
    private let copyEvent: Event
    private let getFloat: Value

    private struct Sensor {
        let ref: CFTypeRef
        let key: String
        let name: String
        let kind: PowerSensor.Kind
    }

    private var sensors: [Sensor] = []
    var serviceCount: Int { sensors.count }

    init?() {
        guard let create = PowerLibrary.symbol("IOHIDEventSystemClientCreate", Create.self),
              let match = PowerLibrary.symbol("IOHIDEventSystemClientSetMatching", Match.self),
              let services = PowerLibrary.symbol("IOHIDEventSystemClientCopyServices", Services.self),
              let property = PowerLibrary.symbol("IOHIDServiceClientCopyProperty", Property.self),
              let event = PowerLibrary.symbol("IOHIDServiceClientCopyEvent", Event.self),
              let value = PowerLibrary.symbol("IOHIDEventGetFloatValue", Value.self),
              let client = create(kCFAllocatorDefault)?.takeRetainedValue() else { return nil }
        self.client = client
        self.match = match
        self.copyServices = services
        self.copyProperty = property
        self.copyEvent = event
        self.getFloat = value
    }

    func scan() {
        sensors = discover(["PrimaryUsagePage": 0xff08], thermal: false)
            + discover(["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5], thermal: true)
    }

    private func discover(_ criteria: [String: Int], thermal: Bool) -> [Sensor] {
        match(client, criteria as CFDictionary)
        let refs = copyServices(client)?.takeRetainedValue() as? [CFTypeRef] ?? []
        return refs.compactMap { ref in
            func property(_ name: String) -> AnyObject? {
                copyProperty(ref, name as CFString)?.takeRetainedValue()
            }
            guard let usage = property("PrimaryUsage") as? NSNumber,
                  let kind = PowerSensor.Kind(rawValue: usage.intValue),
                  (kind == .temperature) == thermal else { return nil }
            let location = (property("LocationID") as? NSNumber)?.uint32Value ?? 0
            let bytes = withUnsafeBytes(of: location.bigEndian) { Array($0) }
            let key = bytes.allSatisfy { (32...126).contains($0) } ? String(decoding: bytes, as: UTF8.self) : ""
            let name = property("Product") as? String ?? ""
            return Sensor(ref: ref, key: key, name: name, kind: kind)
        }
    }

    func read() -> [PowerSensor] {
        sensors.compactMap { sensor in
            let eventType: Int64 = sensor.kind == .temperature ? 15 : 25
            guard let event = copyEvent(sensor.ref, eventType, 0, 0)?.takeRetainedValue() else { return nil }
            let value = getFloat(event, Int32(eventType << 16))
            guard value.isFinite else { return nil }
            return PowerSensor(key: sensor.key, name: sensor.name, kind: sensor.kind, value: value)
        }
    }
}
