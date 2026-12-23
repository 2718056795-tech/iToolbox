import SwiftUI
import UIKit
import Darwin

private actor Sensors {
    private lazy var reader = PowerReader()
    func read(connected: Bool?) -> PowerReading { reader.read(fallbackConnected: connected) }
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
    private let sensors = Sensors()
    let history = ChargeHistory()
    let display = DisplayBridge()
    @Published private(set) var reading = PowerReading()
    @Published private(set) var percent: Int?
    @Published private(set) var connected: Bool?
    @Published private(set) var now = Date()
    private(set) var hasSample = false
    private(set) var power = Trace()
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
            let next = await sensors.read(connected: state == .unknown ? nil : state != .unplugged)
            guard !Task.isCancelled else { return }
            guard token == generation else { continue }
            if start.duration(to: .now) > .seconds(2) {
                pause()
            } else {
                record(next)
            }
            do { try await Task.sleep(until: start + .seconds(1), clock: .continuous) }
            catch { return }
        }
    }

    private func record(_ next: PowerReading) {
        let device = UIDevice.current
        let charge = device.batteryLevel
        percent = charge < 0 ? nil : Int((charge * 100).rounded())
        let live = next.externalConnected
        let date = Date()
        // Compare in memory only. A same-model replacement may advertise
        // an identical menu, even if the disconnect event was missed.
        let serialChanged = reading.serial != nil && reading.serial != next.serial && live == true
        let keyChanged = reading.adapterKey != nil && next.adapterKey != reading.adapterKey
        if serialChanged {
            history.pause()
            path.reset()
            power.interrupt()
        }
        if connected != live || keyChanged {
            power.interrupt()
        }
        reading = next
        connected = live
        if limitedRail { path.reset() }
        else { path.record(next, at: date) }
        let watts = live == true ? next.watts : nil
        power.append(watts, at: date)
        hardware.record(at: date, temperature: next.batteryCelsius, watts: watts,
                        powerBreak: keyChanged || serialChanged || live == false)
        if !hardware.paused, abs(date.timeIntervalSince(hardwareCheckpoint ?? .distantPast)) >= 30 {
            saveHardware()
            hardwareCheckpoint = date
        }
        history.record(at: date, connected: live, percent: percent, watts: watts,
                       temperature: next.batteryCelsius, identity: next.identity, adapterKey: next.adapterKey)
        display.update(watts: watts, percent: percent, paused: false)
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
        reading = PowerReading(externalConnected: false)
        power.interrupt()
        hardware.disconnect()
        history.record(at: Date(), connected: false, percent: percent, watts: nil,
                       temperature: nil, identity: nil, adapterKey: nil)
    }

    func pause() {
        generation += 1
        path.reset()
        hasSample = false
        display.update(watts: connected == true ? reading.watts : nil, percent: percent, paused: true)
        history.pause()
        power.interrupt()
        hardware.pause()
        saveHardware(immediately: true)
        reading = PowerReading()
        connected = nil
        percent = nil
    }
}
