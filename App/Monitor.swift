import SwiftUI
import UIKit

private actor Sensors {
    private lazy var reader = PowerReader()
    func read() -> PowerReading { reader.read() }
}

@MainActor
final class Monitor: ObservableObject {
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
            let next = await sensors.read()
            guard !Task.isCancelled else { return }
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
        let state = device.batteryState
        let live = next.externalConnected ?? (state == .unknown ? nil : state != .unplugged)
        let date = Date()
        if connected != live || (reading.adapterKey != nil && next.adapterKey != reading.adapterKey) {
            power.interrupt()
        }
        reading = next
        connected = live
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

    func pause() {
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
