#if DEBUG && targetEnvironment(simulator)
import Foundation

/// One synthetic reading for the entire dashboard. No persistence or telemetry.
/// This entire file is excluded from both installable builds.
@MainActor
enum DashboardSample {
    private static let named = ProcessInfo.processInfo.arguments.contains("-itb-adapter-fixture")
    static let requested = named || ProcessInfo.processInfo.arguments.contains("-itb-contract-fixture")

    static func populate(_ history: ChargeHistory, at now: Date) -> (HardwareWindow, PowerReading) {
        var details: [String: Any] = ["IsWireless": false, "Voltage": 9000, "Current": 3000]
        if named {
            details["Name"] = "USB-C 模拟充电器"
            details["Manufacturer"] = "模拟数据"
            details["Model"] = "ITB-Test"
            details["SerialString"] = "ITB-DEMO-ONLY"
            details["Source"] = "USB-C"
            details["AdapterPowerTier"] = 2
        }
        let sample = PowerReading(externalConnected: true, details: details,
                                  sensors: [
                                    .init(key: "VQ0u", name: "", kind: .voltage, value: 8.85),
                                    .init(key: "IQ0u", name: "", kind: .current, value: 0.924),
                                    .init(key: "TG0B", name: "battery", kind: .temperature, value: 38.2)
                                  ])
        var window = HardwareWindow()
        for offset in -300...0 {
            let t = Double(offset)
            let date = now.addingTimeInterval(t)
            let temperature = 38.2 + t / 100
            let base = 8.18 + 9.7 / (1 + exp((t + 157) / 16))
            let ripple = 0.43 * sin(t / 6) + 0.27 * sin(t * 2)
            let watts = offset == 0 ? sample.watts : base + ripple + (offset % 47 == 0 ? 1.5 : 0)
            window.record(at: date, temperature: temperature, watts: watts)
            history.record(at: date, connected: true, watts: watts, temperature: temperature,
                           identity: sample.deviceName, adapterKey: sample.adapterKey)
        }
        return (window, sample)
    }
}
#endif
