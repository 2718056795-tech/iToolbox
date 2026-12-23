import SwiftUI
import UIKit
import Darwin

private actor Sensors {
    private lazy var reader = PowerReader()
    func read(connected: Bool?, deviceLevel: Float) -> PowerReading {
        reader.read(fallbackConnected: connected, deviceLevel: deviceLevel)
    }
}

@MainActor
final class Monitor: ObservableObject {
    private(set) var path = PathResistanceMeter()
    static let deviceIdentifier: String = {
        var info = utsname()
        guard uname(&info) == 0 else { return "" }
        return withUnsafeBytes(of: &info.machine) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
    }()
    var limitedRail: Bool {
        Self.deviceIdentifier.hasPrefix("iPhone19,") && reading.connection == "有线" &&
            max(reading.selected?.watts ?? 0, reading.negotiatedWatts ?? 0) > 30
    }
    private var generation = 0
    private var lastSampleStart: ContinuousClock.Instant?
    private let sensors = Sensors()
    let history = ChargeHistory()
    let display = DisplayBridge()
    @Published private(set) var reading = PowerReading()
    var percent: Int? { reading.level?.percent }
    @Published private(set) var connected: Bool?
    @Published private(set) var now = Date()
    private(set) var hasSample = false
    private(set) var hardware: HardwareWindow
    private let hardwareFile: URL?
    private let hardwareWriter = DispatchQueue(label: "iToolbox.hardware", qos: .utility)
    private var hardwareCheckpoint: Date?

    init() {
        let folder = try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        let file = folder?.appendingPathComponent("iToolbox-Hardware-v1.plist")
        hardwareFile = file
        hardware = HardwareWindow(saved: file.flatMap { try? Data(contentsOf: $0) })
    }

    private func saveHardware(immediately: Bool = false) {
        guard let file = hardwareFile, !hardware.samples.isEmpty else { return }
        let window = hardware
        let write: @Sendable () -> Void = {
            guard let data = window.snapshot() else { return }
            // The graph is a disposable local cache. It never contributes to charging statistics.
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        if immediately { hardwareWriter.sync(execute: write) }
        else { hardwareWriter.async(execute: write) }
    }

    var thermal: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "正常"
        case .fair: "轻度发热"
        case .serious: "明显发热"
        case .critical: "临界"
        @unknown default: "未知"
        }
    }
    var supply: String {
        switch connected {
        case true: reading.connection.map { $0 + "供电" } ?? "已接入电源"
        case false: "未接入电源"
        default: "供电状态未知"
        }
    }

    func run() async {
        UIDevice.current.isBatteryMonitoringEnabled = true
        while !Task.isCancelled {
            let start = ContinuousClock.now
            let token = generation
            let state = UIDevice.current.batteryState
            let next = await sensors.read(connected: state == .unknown ? nil : state != .unplugged,
                                          deviceLevel: UIDevice.current.batteryLevel)
            guard !Task.isCancelled else { return }
            guard token == generation else { continue }
            if start.duration(to: .now) > .seconds(2) {
                pause()
            } else {
                lastSampleStart = start
                record(next)
            }
            do { try await Task.sleep(until: start + .seconds(1), clock: .continuous) }
            catch { return }
        }
    }

    private func record(_ next: PowerReading) {
        let live = next.externalConnected
        let date = Date()
        // Compare in memory only. A same-model replacement may advertise
        // an identical menu, even if the disconnect event was missed.
        let serialChanged = reading.serial != nil && reading.serial != next.serial && live == true
        let keyChanged = reading.adapterKey != nil && next.adapterKey != reading.adapterKey
        if serialChanged {
            history.pause()
            path.reset()
        }
        reading = next
        connected = live
        if limitedRail { path.reset() }
        else { path.record(next, at: date) }
        let watts = live == true ? next.watts : nil
        hardware.record(at: date, temperature: next.batteryCelsius, watts: watts,
                        powerBreak: keyChanged || serialChanged || live == false)
        if !hardware.paused, abs(date.timeIntervalSince(hardwareCheckpoint ?? .distantPast)) >= 30 {
            saveHardware()
            hardwareCheckpoint = date
        }
        history.record(at: date, connected: live, percent: percent, watts: watts,
                       temperature: next.batteryCelsius, identity: next.identity, adapterKey: next.adapterKey,
                       levelSource: next.level?.source, matchingSources: next.level?.matchingSources ?? [])
        display.update(watts: watts, level: reading.level, paused: false)
        now = date
        hasSample = true
    }

    // A quick unplug/replug can occur entirely between two timer reads.
    // Invalidate any in-flight read before reacting to the next connection.
    func batteryStateChanged() {
        generation += 1
        guard UIDevice.current.batteryState == .unplugged, connected == true else { return }
        path.reset()
        connected = false
        let unplugged = BatteryLevel.onDisconnect(previous: reading.level,
                                                  age: lastSampleStart?.duration(to: .now),
                                                  device: UIDevice.current.batteryLevel)
        reading = PowerReading(externalConnected: false, level: unplugged)
        hardware.disconnect()
        // A background transition can happen before the next sensor tick.
        // Clear the published input now so pause() cannot freeze the old watts.
        display.update(watts: nil, level: reading.level, paused: false)
        history.record(at: Date(), connected: false, percent: percent, watts: nil,
                       temperature: nil, identity: nil, adapterKey: nil)
    }

    func pause() {
        generation += 1
        path.reset()
        hasSample = false
        lastSampleStart = nil
        display.update(watts: connected == true ? reading.watts : nil, level: reading.level, paused: true)
        history.pause()
        hardware.pause()
        saveHardware(immediately: true)
        reading = PowerReading()
        connected = nil
    }
}
