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
    private static let partialRailModel: Bool = {
        var info = utsname()
        guard uname(&info) == 0 else { return false }
        return withUnsafeBytes(of: &info.machine) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self).hasPrefix("iPhone19,")
        }
    }()
    var limitedRail: Bool {
        Self.partialRailModel && reading.connection == "有线" &&
            max(reading.selected?.watts ?? 0, reading.negotiatedWatts ?? 0) > 30
    }
    private var generation = 0
    private let sensors = Sensors()
    private let interfaces = NetworkReader()
    let history = ChargeHistory()
    let display = DisplayBridge()
    @Published private(set) var reading = PowerReading()
    @Published private(set) var rate: NetworkRate?
    @Published private(set) var percent: Int?
    @Published private(set) var connected: Bool?
    @Published private(set) var now = Date()
    @Published var burst = false
    private(set) var hasSample = false
    private(set) var power = Trace()
    private(set) var down = Trace()
    private(set) var up = Trace()
    private(set) var temperature = Trace()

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
        interfaces.reset()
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
        if reading.serial != nil && reading.serial != next.serial && live == true {
            history.pause()
            path.reset()
            power.interrupt()
        }
        if connected != live || (reading.adapterKey != nil && next.adapterKey != reading.adapterKey) {
            power.interrupt()
        }
        reading = next
        connected = live
        if limitedRail { path.reset() }
        else { path.record(next, at: date) }
        let watts = live == true ? next.watts : nil
        rate = interfaces.sample()
        if rate?.alert == true { burst = true }
        power.append(watts, at: date)
        down.append(rate.map { $0.download / 1e6 }, at: date)
        up.append(rate.map { $0.upload / 1e6 }, at: date)
        temperature.append(next.batteryCelsius, at: date)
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
        history.record(at: Date(), connected: false, percent: percent, watts: nil,
                       temperature: nil, identity: nil, adapterKey: nil)
    }

    func pause() {
        generation += 1
        path.reset()
        hasSample = false
        display.update(watts: connected == true ? reading.watts : nil, percent: percent, paused: true)
        history.pause()
        interfaces.reset()
        power.interrupt()
        down.interrupt()
        up.interrupt()
        temperature.interrupt()
        reading = PowerReading()
        rate = nil
        connected = nil
        percent = nil
    }
}
