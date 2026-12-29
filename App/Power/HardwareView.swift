import SwiftUI
import Darwin

struct HardwareView: View {
    @ObservedObject var monitor: Monitor
    @State private var expanded = false
    @Environment(\.dashboardMotionEnabled) private var motion

    var body: some View {
        Panel {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    battery.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                    thermal.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 16) {
                    battery
                    thermal
                }
            }
            Divider()
            Button {
                withAnimation(motion ? .easeInOut(duration: 0.22) : nil) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    ResponsiveRow {
                        HStack(spacing: 8) {
                            Image(systemName: "chart.xyaxis.line")
                                .foregroundStyle(Color.toolboxWarning)
                                .accessibilityHidden(true)
                            Text("温度与功率对比")
                                .foregroundStyle(.primary)
                        }
                        .font(.subheadline.weight(.medium))
                        Spacer(minLength: 0)
                        if let chip = PhoneChip.name {
                            Text("\(chip) · \(PhoneChip.cores) 核")
                                .font(.footnote).monospacedDigit().foregroundStyle(Color.toolboxDetail)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PanelButtonStyle())
            .accessibilityIdentifier("hardware-comparison")
            .accessibilityValue(expanded ? "已展开" : "已收起")
            if expanded { HardwareTimeline(monitor: monitor) }
        }
    }

    private var battery: some View {
        let celsius = monitor.reading.batteryCelsius
        return VStack(alignment: .leading, spacing: 4) {
            CardTitle(title: "电池温度", icon: "thermometer.medium", color: .toolboxDetail)
                .foregroundStyle(Color.toolboxDetail)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(decimal(celsius)).font(.title.weight(.medium))
                    .monospacedDigit().rollingDigits(celsius)
                Text("°C").font(.headline).foregroundStyle(Color.toolboxDetail)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("电池温度")
        .accessibilityValue(celsius.map { "\(decimal($0)) 摄氏度" } ?? "暂无读数")
        .accessibilityAddTraits(.isHeader)
    }

    private var thermal: some View {
        VStack(alignment: .leading, spacing: 4) {
            CardTitle(title: "系统热状态", icon: "waveform.path.ecg", color: .secondary)
                .foregroundStyle(Color.toolboxDetail)
            Text(monitor.thermal).font(.title.weight(.medium))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

@MainActor private enum PhoneChip {
    static var cores: Int {
        #if DEBUG && targetEnvironment(simulator)
        if DashboardSample.requested { return 6 }
        #endif
        return ProcessInfo.processInfo.processorCount
    }

    // Only known identifiers. An identifier prefix alone cannot distinguish
    // generations or Pro models. Never show the host chip on the simulator.
    static let name: String? = {
        #if DEBUG && targetEnvironment(simulator)
        return DashboardSample.requested ? "A17 Pro" : nil
        #elseif targetEnvironment(simulator)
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

private struct HardwareTimeline: View {
    @ObservedObject var monitor: Monitor
    @State private var selection: Date?

    private var window: HardwareWindow { monitor.hardware }
    private var cursor: HardwareWindow.Sample? { window.selected(at: selection) }
    private var atEnd: Bool { cursor?.position == window.samples.last?.position }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("五分钟同步曲线").font(.headline)
                .accessibilityAddTraits(.isHeader)
            if window.temperature.points.isEmpty && window.power.points.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "chart.xyaxis.line")
                        .font(.title3).accessibilityHidden(true)
                    Text("暂无有效监测读数")
                        .font(.subheadline.weight(.medium))
                    Text(emptyDescription)
                        .font(.footnote)
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 176)
            } else {
                Text(window.samples.count > 1
                     ? "拖动滑块同时查看温度和功率。两图纵轴各自缩放。"
                     : "上下两图时间同步，纵轴各自缩放。")
                    .font(.footnote).foregroundStyle(.secondary)
                track("电池温度", "°C", window.temperature, .toolboxWarning, value: cursor?.temperature)
                track("输入功率", "W", window.power, .toolboxPower,
                      value: atEnd && monitor.connected == false ? nil : cursor?.watts,
                      showCurrent: monitor.connected == true)
                if let cursor { playbackControls(cursor) }
            }
        }
    }

    private var emptyDescription: String {
        if !monitor.hasSample { return "请保持应用在前台，等待首次采样。" }
        if monitor.connected == false { return "接入电源后可查看输入功率。系统暂未提供可读取的电池温度。" }
        return "当前系统或运行环境未提供可读取的电池温度或输入功率。"
    }

    @ViewBuilder private func playbackControls(_ cursor: HardwareWindow.Sample) -> some View {
        if !window.resumes.isEmpty {
            Label("已折叠暂停时段，虚线标记恢复采样的位置。", systemImage: "pause.circle")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if window.samples.count > 1 {
            let last = window.samples.count - 1
            Slider(value: Binding(get: { Double(window.selectedIndex(at: selection) ?? last) },
                                  set: { selection = window.scrubPosition(Int($0.rounded())) }),
                   in: 0...Double(last), step: 1)
            .accessibilityLabel("查看监测读数")
            .accessibilityValue(spokenSample(cursor))
        }
        ResponsiveRow {
            Text((atEnd ? (window.paused ? "上次采样 " : "当前采样 ") : "选中时间 ") + clock(cursor.date))
                .monospacedDigit()
            if window.samples.count > 1 {
                Spacer(minLength: 0)
                Button { selection = nil } label: {
                    Text("回到最新")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(atEnd)
            }
        }
        .font(.subheadline)
    }

    private func clock(_ date: Date) -> String {
        date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .standard)
    }

    private func spokenSample(_ sample: HardwareWindow.Sample) -> String {
        let temperature = sample.temperature.map { decimal($0) + " 摄氏度" } ?? "暂无温度"
        let watts = atEnd && monitor.connected == false ? nil : sample.watts
        let power = watts.map { decimal($0) + " 瓦" } ?? "暂无功率"
        return [clock(sample.date), temperature, power].joined(separator: "，")
    }

    private func track(_ label: String, _ unit: String, _ trace: Trace, _ color: Color, value: Double?,
                       showCurrent: Bool = true) -> some View {
        VStack(spacing: 5) {
            ResponsiveRow {
                Text(label).fontWeight(.medium)
                Spacer()
                Text(decimal(value) + " " + unit).monospacedDigit()
            }.font(.subheadline)
            Trend(trace: trace, end: window.end, color: color, seconds: HardwareWindow.duration, height: 56,
                  resumes: window.resumes, showCurrent: showCurrent && !window.paused,
                  cursor: atEnd ? nil : cursor?.position, measurement: label + "（" + unit + "）")
        }
    }
}
