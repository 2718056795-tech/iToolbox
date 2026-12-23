import SwiftUI
import Darwin

struct HardwareView: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        VStack(spacing: 14) {
            Panel {
                CardTitle(title: "系统热状态", icon: "thermometer.medium", color: .toolboxTint)
                Text(monitor.thermal).font(.largeTitle.weight(.medium))
                Text("iOS 综合评估的发热程度，与单个温度传感器的读数可能不同。")
                    .font(.footnote).foregroundStyle(.secondary)
                Divider()
                ResponsiveRow {
                    Label(PhoneChip.name ?? "芯片型号 —", systemImage: "cpu")
                        .font(.headline)
                    Spacer()
                    Text("\(ProcessInfo.processInfo.processorCount) 核")
                        .font(.subheadline.bold()).monospacedDigit()
                }
                Text(PhoneChip.name == nil
                     ? "未找到与本机匹配的芯片资料。"
                     : "芯片根据已知设备标识匹配，核心数由系统提供。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            TemperatureMap(temperatures: monitor.reading.temperatures)
            HardwareTimeline(monitor: monitor)
        }
    }
}

@MainActor private enum PhoneChip {
    // Only known identifiers. An identifier prefix alone cannot distinguish
    // generations or Pro models. Never show the host chip on the simulator.
    static let name: String? = {
        #if targetEnvironment(simulator)
        return nil
        #else
        let id = Monitor.deviceIdentifier
        switch id {
        case "iPhone11,2", "iPhone11,4", "iPhone11,6", "iPhone11,8": return "A12 仿生"
        case "iPhone12,1", "iPhone12,3", "iPhone12,5", "iPhone12,8": return "A13 仿生"
        case "iPhone13,1", "iPhone13,2", "iPhone13,3", "iPhone13,4": return "A14 仿生"
        case "iPhone14,2", "iPhone14,3", "iPhone14,4", "iPhone14,5",
             "iPhone14,6", "iPhone14,7", "iPhone14,8": return "A15 仿生"
        case "iPhone15,2", "iPhone15,3", "iPhone15,4", "iPhone15,5": return "A16 仿生"
        case "iPhone16,1", "iPhone16,2": return "A17 Pro"
        case "iPhone17,1", "iPhone17,2": return "A18 Pro"
        case "iPhone17,3", "iPhone17,4", "iPhone17,5": return "A18"
        case "iPhone18,1", "iPhone18,2", "iPhone18,4": return "A19 Pro"
        case "iPhone18,3": return "A19"
        default: return nil
        }
        #endif
    }()
}

private struct TemperatureMap: View {
    let temperatures: [String: Double]
    @Environment(\.dashboardMotionEnabled) private var motion

    private struct Zone: Identifiable {
        let id: Int
        let name: String
        let x: CGFloat
        let y: CGFloat
    }

    private let zones = [
        Zone(id: 1, name: "相机", x: 36, y: 37),
        Zone(id: 2, name: "射频", x: 91, y: 29),
        Zone(id: 3, name: "芯片", x: 78, y: 63),
        Zone(id: 4, name: "屏幕", x: 105, y: 91),
        Zone(id: 5, name: "无线线圈", x: 64, y: 129),
        Zone(id: 6, name: "电池", x: 43, y: 181),
        Zone(id: 7, name: "机身", x: 104, y: 198),
        Zone(id: 8, name: "充电芯片", x: 64, y: 231)
    ]

    var body: some View {
        Panel {
            CardTitle(title: "内部温度分布", icon: "iphone.gen3", color: .secondary)
            if temperatures.isEmpty {
                Text("暂时读不到区域温度。可用的传感器取决于机型、系统和容器权限。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        diagram
                        legend.fixedSize(horizontal: true, vertical: false)
                    }.frame(maxWidth: .infinity)
                    VStack(spacing: 16) {
                        diagram
                        legend
                    }
                }
                HStack(spacing: 8) {
                    Text("较低")
                    Capsule().fill(LinearGradient(colors: [20.0, 30, 40, 50].map { tint($0) },
                                                 startPoint: .leading, endPoint: .trailing))
                        .frame(height: 6)
                    Text("较高")
                }
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityHidden(true)
                Text("颜色仅表示读数高低，编号标注大致位置。实际布局因机型而异。仅列出可读的 IOHID 数据，按传感器名称分区，电池取中位数，其他区域取最高值。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var diagram: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24)
                .fill(Color.toolboxWell)
                .overlay(RoundedRectangle(cornerRadius: 24).stroke(.secondary.opacity(0.5), lineWidth: 3))
            Group {
                RoundedRectangle(cornerRadius: 14).frame(width: 48, height: 48).position(x: 36, y: 37)
                RoundedRectangle(cornerRadius: 9).frame(width: 44, height: 62).position(x: 90, y: 45)
                RoundedRectangle(cornerRadius: 12).frame(width: 99, height: 129).position(x: 64, y: 147)
                Capsule().frame(width: 26, height: 4).position(x: 64, y: 252)
            }.foregroundStyle(.secondary.opacity(0.16))
            Circle().stroke(.secondary.opacity(0.28), lineWidth: 5)
                .frame(width: 76, height: 76).position(x: 64, y: 129)
            ForEach(zones) { zone in
                if let celsius = temperatures[zone.name] {
                    badge(zone.id, celsius: celsius)
                        .background(Circle().fill(tint(celsius).opacity(0.18)).padding(-4))
                        .position(x: zone.x, y: zone.y)
                }
            }
        }
        .frame(width: 128, height: 260)
        .accessibilityHidden(true)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(zones) { zone in
                if let celsius = temperatures[zone.name] {
                    HStack(spacing: 6) {
                        badge(zone.id, celsius: celsius)
                        Text(zone.name)
                        Spacer(minLength: 4)
                        Text(decimal(celsius) + " °C")
                            .monospacedDigit().fontWeight(.semibold)
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // A fixed visual scale keeps identical readings the same color when another
    // sensor changes or disappears. It does not determine the iOS thermal state.
    private func tint(_ celsius: Double) -> Color {
        let fraction = min(1, max(0, (celsius - 20) / 30))
        let hue = (0.62 + 0.43 * fraction).truncatingRemainder(dividingBy: 1)
        return Color(hue: hue, saturation: 0.78, brightness: 0.68)
    }

    private func badge(_ id: Int, celsius: Double) -> some View {
        Text("\(id)").font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white).frame(width: 22, height: 22)
            .background(tint(celsius), in: Circle())
            .animation(motion ? .easeInOut(duration: 0.46) : nil, value: celsius)
    }
}

private struct HardwareTimeline: View {
    @ObservedObject var monitor: Monitor
    @State private var selection: Date?
    private let duration: TimeInterval = 300
    private var start: Date { monitor.now.addingTimeInterval(-duration) }
    private var cursor: Date {
        if let selection, selection >= start, selection <= monitor.now { return selection }
        return monitor.now
    }

    var body: some View {
        Panel {
            CardTitle(title: "五分钟同步曲线", icon: "chart.xyaxis.line", color: .secondary)
            Text("横向时间一致，纵向刻度各自缩放。同步变化不能说明因果关系。")
                .font(.footnote).foregroundStyle(.secondary)
            track("电池温度", "°C", monitor.temperature, .orange)
            track("输入功率", "W", monitor.power, .toolboxTint)
            Slider(value: Binding(get: { cursor.timeIntervalSince(start) }, set: { offset in
                selection = offset >= duration ? nil : start.addingTimeInterval(offset)
            }), in: 0...duration)
            .accessibilityLabel("查看最近五分钟的读数")
            .accessibilityValue(clock(cursor))
            ResponsiveRow {
                Text("选中时间 " + clock(cursor)).monospacedDigit()
                Spacer()
                Button("回到现在") { selection = nil }
                    .disabled(cursor == monitor.now)
            }
            .font(.subheadline)
        }
    }

    private func clock(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .standard)
    }

    private func track(_ label: String, _ unit: String, _ trace: Trace, _ color: Color) -> some View {
        let time = cursor
        let nearest = trace.points.min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }
        let value = nearest.flatMap { abs($0.time.timeIntervalSince(time)) <= 0.6 ? $0.value : nil }
        let fraction = time.timeIntervalSince(start) / duration
        return VStack(spacing: 5) {
            HStack {
                Text(label).fontWeight(.medium)
                Spacer()
                Text(decimal(value) + " " + unit).monospacedDigit()
            }.font(.subheadline)
            Trend(trace: trace, end: monitor.now, color: color, seconds: duration, height: 56)
                .overlay {
                    GeometryReader { proxy in
                        Rectangle().fill(.secondary.opacity(0.6))
                            .frame(width: 1)
                            .offset(x: proxy.size.width * CGFloat(fraction))
                    }
                }
        }
    }
}
