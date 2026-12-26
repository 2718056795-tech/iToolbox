import Foundation

/// Two-line summary for the live dashboard only. Do not reuse the more
/// permissive display name as an identity for grouping charging sessions.
struct AdapterSummary: Equatable, Sendable {
    struct Metric: Equatable, Sendable {
        let label: String
        let value: String
    }

    let connected: Bool
    let wireless: Bool
    let title: String
    let shortTitle: String
    let detail: String
    let metric: Metric?
    let spoken: String

    init(_ reading: PowerReading, deviceIdentifier: String, fallbackConnected: Bool? = nil) {
        let state = reading.externalConnected ?? fallbackConnected
        connected = state == true
        wireless = connected && reading.connection == "无线"
        let heading = "充电头识别"
        guard connected else {
            title = heading
            shortTitle = heading
            detail = state == false ? "未连接充电器" : "供电状态未知"
            metric = nil
            spoken = heading + "，" + detail
            return
        }

        let port = reading.transport(deviceIdentifier: deviceIdentifier)
        // A connector is not a product name. Keep the useful manufacturer
        // or model even when the other half of the identity is absent.
        let name = reading.deviceName.flatMap { text -> String? in
            if text == reading.serial || ["usb-c", "usb", "lightning", "无线", "有线"].contains(text.lowercased()) {
                return nil
            }
            return text
        }
        let maker = reading.manufacturer.flatMap { $0 == reading.serial ? nil : $0 }
        let model = reading.model.flatMap { $0 == reading.serial ? nil : $0 }
        let pair = [maker, model == maker ? nil : model].compactMap { $0 }.joined(separator: " · ")
        title = name ?? (pair.isEmpty ? heading : pair)
        shortTitle = !pair.isEmpty && pair.count < title.count ? pair : title

        let profile = reading.contract.map { p in
            Self.quantity(p.volts) + " V × " + Self.quantity(p.amps) + " A"
        }
        let secondary: String?
        if let profile {
            secondary = profile
        } else if !reading.profiles.isEmpty {
            secondary = "\(reading.profiles.count) 个档位"
        } else {
            secondary = reading.powerTier.map { "功率等级 \($0)" }
        }
        let fields = [port, secondary].compactMap { $0 }
        detail = fields.isEmpty ? "已接入电源" : fields.joined(separator: " · ")

        // Never infer a contract from the live inputs, an advertised PDO,
        // the adapter's name, or the raw Watts field.
        if let watts = reading.negotiatedWatts {
            metric = Metric(label: "协商上限", value: Self.watts(watts))
        } else if let watts = reading.reportedWatts {
            metric = Metric(label: "上报功率", value: Self.watts(watts))
        } else {
            metric = nil
        }

        var description = [heading]
        if title != heading { description.append(title) }
        if let port { description.append("连接方式 " + port) }
        if let secondary { description.append(profile == nil ? secondary : "协商档位 " + secondary) }
        if fields.isEmpty { description.append(detail) }
        if let metric { description.append(metric.label + " " + metric.value) }
        spoken = description.joined(separator: "，")
    }

    private static func quantity(_ value: Double, digits: Int = 3) -> String {
        value.formatted(.number.locale(Locale(identifier: "zh_CN"))
            .grouping(.never).precision(.fractionLength(0...digits)))
    }

    private static func watts(_ value: Double) -> String {
        value < 0.1 ? "< 0.1 W" : quantity(value, digits: 1) + " W"
    }
}
