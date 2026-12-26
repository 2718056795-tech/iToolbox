import SwiftUI
import Darwin

struct HardwareView: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        Panel {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 18) {
                    battery.fixedSize()
                    Spacer(minLength: 0)
                    thermal.fixedSize()
                }
                VStack(alignment: .leading, spacing: 14) {
                    battery
                    thermal
                }
            }
            DisclosureGroup {
                HardwareTimeline(monitor: monitor)
                    .padding(.top, 8)
            } label: {
                Label("温度与功率对比", systemImage: "chart.xyaxis.line")
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("hardware-comparison")
            Divider()
            ResponsiveRow {
                Label(PhoneChip.name ?? "芯片型号 —", systemImage: "cpu")
                    .font(.headline)
                Spacer()
                Text("\(ProcessInfo.processInfo.processorCount) 核")
                    .font(.subheadline.bold()).monospacedDigit()
            }
        }
    }

    private var battery: some View {
        let celsius = monitor.reading.batteryCelsius
        return VStack(alignment: .leading, spacing: 6) {
            CardTitle(title: "电池温度", icon: "thermometer.medium", color: .toolboxTint)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(decimal(celsius)).font(.largeTitle.weight(.medium))
                    .monospacedDigit().rollingDigits(celsius)
                Text("°C").font(.title3).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("电池温度")
        .accessibilityValue(celsius.map { "\(decimal($0)) 摄氏度" } ?? "暂无读数")
        .accessibilityAddTraits(.isHeader)
    }

    private var thermal: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardTitle(title: "系统热状态", icon: "waveform.path.ecg", color: .secondary)
            Text(monitor.thermal).font(.largeTitle.weight(.medium))
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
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
                Text("上下两条曲线共用监测时间，纵轴各自缩放。系统热状态由 iOS 综合评估。")
                    .font(.footnote).foregroundStyle(.secondary)
                track("电池温度", "°C", window.temperature, .orange, value: cursor?.temperature)
                track("输入功率", "W", window.power, .toolboxTint,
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
            Slider(value: Binding(get: { cursor.position.timeIntervalSince(window.start) }, set: { offset in
                let position = window.start.addingTimeInterval(offset)
                selection = position >= window.end ? nil : max(position, window.samples.first?.position ?? window.end)
            }), in: 0...HardwareWindow.duration)
            .accessibilityLabel("查看监测读数")
            .accessibilityValue(clock(cursor.date))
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

    private func track(_ label: String, _ unit: String, _ trace: Trace, _ color: Color, value: Double?,
                       showCurrent: Bool = true) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(label).fontWeight(.medium)
                Spacer()
                Text(decimal(value) + " " + unit).monospacedDigit()
            }.font(.subheadline)
            Trend(trace: trace, end: window.end, color: color, seconds: HardwareWindow.duration, height: 56,
                  resumes: window.resumes, showCurrent: showCurrent && !window.paused,
                  cursor: atEnd ? nil : cursor?.position)
        }
    }
}
