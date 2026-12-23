import SwiftUI
import Charts

private enum DashboardMotionKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var dashboardMotionEnabled: Bool {
        get { self[DashboardMotionKey.self] }
        set { self[DashboardMotionKey.self] = newValue }
    }
}

struct PanelButtonStyle: ButtonStyle {
    @Environment(\.dashboardMotionEnabled) private var motion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .scaleEffect(motion && configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(motion ? .spring(duration: 0.28, bounce: 0.18) : nil, value: configuration.isPressed)
    }
}

private struct RollingDigits: ViewModifier {
    @Environment(\.dashboardMotionEnabled) private var motion
    let value: Double?

    func body(content: Content) -> some View {
        if let value, motion {
            content
                .contentTransition(.numericText(value: value))
                .animation(.snappy(duration: 0.28), value: value)
        } else {
            content
        }
    }
}

extension View {
    func rollingDigits(_ value: Double?) -> some View {
        modifier(RollingDigits(value: value))
    }
}

func decimal(_ number: Double?, digits: Int = 1) -> String {
    guard let number else { return "—" }
    return number.formatted(.number.precision(.fractionLength(digits)))
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .panelSurface()
    }
}

struct ResponsiveRow<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10, content: content)
            VStack(alignment: .leading, spacing: 8, content: content)
        }
    }
}

struct Trend: View {
    let trace: Trace
    let end: Date
    let color: Color
    var seconds: Double = 300
    var height: CGFloat = 88
    var scale = false
    var emptyMessage = "暂无读数"
    var resumes: [Date] = []
    var showCurrent = true
    var cursor: Date? = nil
    @Environment(\.dashboardMotionEnabled) private var motion
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let start = end.addingTimeInterval(-seconds)
        let points = trace.points.filter { $0.time >= start && $0.time <= end }
        if points.isEmpty {
            VStack(spacing: 7) {
                if scale {
                    Image(systemName: "clock")
                        .font(.title2.weight(.regular))
                        .accessibilityHidden(true)
                }
                Text(emptyMessage)
                    .font(scale ? .subheadline : .caption)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.secondary)
            .padding(.vertical, scale ? 12 : 0)
            .frame(maxWidth: .infinity, minHeight: height)
            .overlay(alignment: .bottom) {
                if scale { timeTicks }
            }
        } else {
            plot(points, from: start)
        }
    }

    private var timeTicks: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(0...30, id: \.self) { tick in
                let minute = tick.isMultiple(of: 6)
                Rectangle().fill(.primary.opacity(minute ? 0.23 : 0.10))
                    .frame(width: 1, height: minute ? 7 : 3)
                if tick < 30 { Spacer(minLength: 0) }
            }
        }
        .accessibilityHidden(true)
    }

    private func marker(glow: Color) -> some View {
        Circle().fill(color)
            .frame(width: scale ? 12 : 7, height: scale ? 12 : 7)
            .background { Circle().fill(.white).padding(scale ? -3 : -1.5) }
            .background {
                if scale && !solid {
                    RadialGradient(colors: [glow.opacity(0.8), .clear],
                                   center: .center, startRadius: 6, endRadius: 27)
                        .frame(width: 54, height: 54)
                }
            }
    }

    private func plot(_ points: [TracePoint], from start: Date) -> some View {
        let upper = max(1, (points.map(\.value).max() ?? 1) * 1.16)
        let latest = points.last.flatMap { showCurrent && end.timeIntervalSince($0.time) < 1 ? $0 : nil }
        // Do not move the last marker across a disconnect or a missing sample.
        let continuous = points.count >= 2 && latest?.segment == points[points.count - 2].segment
        let glow = scale ? Color.toolboxGlow : color
        let wash = LinearGradient(colors: [glow.opacity(scale ? 0.40 : 0.20), glow.opacity(0.025)],
                                  startPoint: .top, endPoint: .bottom)
        return Chart {
            ForEach(points) { point in
                AreaMark(x: .value("时间", point.time), y: .value("数值", point.value),
                         series: .value("区间", point.segment), stacking: .unstacked)
                    .interpolationMethod(.monotone)
                    .foregroundStyle(wash)
                LineMark(x: .value("时间", point.time), y: .value("数值", point.value),
                         series: .value("区间", point.segment))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: scale ? 2.5 : 2, lineCap: .round, lineJoin: .round))
            }
            ForEach(resumes, id: \.self) { position in
                RuleMark(x: .value("恢复采样", position))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            if let cursor {
                RuleMark(x: .value("选中时间", cursor))
                    .foregroundStyle(Color.primary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
            if let latest {
                PointMark(x: .value("时间", latest.time), y: .value("数值", latest.value))
                    .symbol { marker(glow: glow) }
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: min(0, points.map(\.value).min() ?? 0)...upper)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { _ in
                if scale { AxisValueLabel() }
            }
        }
        .padding(.trailing, scale ? 10 : 0)
        .background(alignment: .bottom) {
            Rectangle().fill(.primary.opacity(0.12)).frame(height: 0.75)
        }
        .padding(.bottom, scale ? 6 : 0)
        .frame(height: height)
        .animation(motion && continuous ? .easeInOut(duration: 0.36) : nil, value: end)
    }
}

struct CardTitle: View {
    let title: String
    let icon: String
    let color: Color
    var pulse = 0

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .foregroundStyle(color)
                .symbolEffect(.bounce, value: pulse)
                .accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold))
        }
    }
}

struct PowerPanel: View {
    @ObservedObject var monitor: Monitor
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 64
    @Environment(\.dashboardMotionEnabled) private var motion
    @State private var plugPulse = 0
    @State private var showBatterySource = false

    private var batteryIcon: String {
        guard let percent = monitor.percent else { return "questionmark.circle" }
        switch percent {
        case 88...: return "battery.100percent"
        case 63...: return "battery.75percent"
        case 38...: return "battery.50percent"
        case 13...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    private var header: some View {
        ResponsiveRow {
            CardTitle(title: "充电功率", icon: "bolt.fill", color: .toolboxTint, pulse: plugPulse)
            Spacer(minLength: 0)
            Button { showBatterySource = true } label: {
                HStack(spacing: 6) {
                    Text(monitor.reading.level?.text ?? "—").monospacedDigit()
                    Image(systemName: batteryIcon)
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .font(.subheadline.weight(.medium))
            .accessibilityLabel(monitor.reading.level.map { "电量 " + $0.text } ?? "电量未知")
            .accessibilityHint("查看电量来源和精度")
            .accessibilityIdentifier("battery-source")
            .popover(isPresented: $showBatterySource) {
                batteryExplanation.presentationCompactAdaptation(.popover)
            }
        }
        .foregroundStyle(.secondary)
    }

    private var batteryExplanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let level = monitor.reading.level {
                Text("电量 · " + level.text).font(.headline).monospacedDigit()
                Text("来源 · " + level.source.name).font(.subheadline).foregroundStyle(.secondary)
                Text(level.approximate
                     ? "iOS 可能只按 5% 一档提供电量，实际百分比请看状态栏。"
                     : "取自本机最近一次读数，状态栏可能先一步更新。")
            } else {
                Text("电量暂不可用").font(.headline)
                Text("系统尚未返回有效电量，请以状态栏为准。")
            }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .frame(idealWidth: 244, maxWidth: 296, alignment: .leading)
        .padding(20)
        .accessibilityIdentifier("battery-explanation")
    }

    private func figure(_ watts: Double?) -> some View {
        let fontSize = min(size, 80)
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(decimal(watts))
                .font(.system(size: fontSize, weight: .medium))
                .tracking(-fontSize * 0.025)
                .foregroundStyle(.primary)
                .rollingDigits(watts)
            Text("W").font(.system(size: fontSize * 0.41, weight: .medium)).foregroundStyle(.secondary)
        }
        .lineLimit(1).minimumScaleFactor(0.72)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(watts == nil ? "暂无功率读数" : "\(decimal(watts)) 瓦")
    }

    private var emptyMessage: String {
        switch monitor.connected {
        case true:
            let reading = monitor.reading
            if reading.connection == nil && (reading.usbVolts != nil || reading.wirelessVolts != nil) {
                return "无法确定当前输入路径，暂不显示功率。"
            }
            return "缺少同一输入路径的有效电压或电流，暂时无法计算功率。"
        case false: return "接入电源后显示功率曲线"
        default: return "等待系统提供充电读数"
        }
    }

    var body: some View {
        let on = monitor.connected == true
        let power = monitor.reading
        let window = monitor.hardware
        let current = on && !window.paused && power.watts != nil
        Panel {
            VStack(alignment: .leading, spacing: 2) {
                header
                figure(current ? power.watts : nil)
                ResponsiveRow {
                    Text(monitor.supply)
                    Spacer(minLength: 0)
                    Text("\(decimal(on ? power.volts : nil, digits: 2)) V × \(decimal(on ? power.amps : nil, digits: 2)) A")
                        .monospacedDigit()
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            VStack(spacing: 6) {
                Trend(trace: window.power, end: window.end, color: .toolboxTint,
                      seconds: HardwareWindow.duration, height: 88, scale: true,
                      emptyMessage: emptyMessage, resumes: window.resumes, showCurrent: current)
                HStack {
                    Text("最近 5 分钟有效监测")
                    Spacer()
                    if window.paused && !window.power.points.isEmpty {
                        Text("已暂停")
                    } else if !window.resumes.isEmpty && !window.power.points.isEmpty {
                        Text("虚线为恢复点")
                    } else if current {
                        Text("当前")
                    }
                }.font(.caption).foregroundStyle(.secondary)
            }
            if on && power.watts == nil && !window.power.points.isEmpty {
                Text(emptyMessage).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .onChange(of: monitor.connected) { previous, current in
            if motion && previous == false && current == true { plugPulse += 1 }
        }
    }
}

struct AdapterPanel: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var history: ChargeHistory
    @Environment(\.dashboardMotionEnabled) private var motion
    @State private var expanded = false

    private var reading: PowerReading {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-itb-adapter-fixture") {
            return PowerReading(externalConnected: true, details: [
                "Name": "USB-C 模拟充电器", "Manufacturer": "模拟数据", "Model": "ITB-Test",
                "SerialString": "ITB-DEMO-ONLY", "Source": "USB-C", "IsWireless": false,
                "AdapterPowerTier": 2, "Voltage": 9000, "Current": 3000
            ])
        }
        #endif
        return monitor.reading
    }

    private var on: Bool { (reading.externalConnected ?? monitor.connected) == true }

    private var identity: some View {
        let detail = on
            ? (reading.identity ?? "未识别品牌与型号")
            : (monitor.connected == false ? "未连接充电器" : monitor.supply)
        return VStack(alignment: .leading, spacing: 2) {
            Text("充电头识别").font(.headline).foregroundStyle(.primary)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        let watts = decimal(reading.negotiatedWatts)
        Panel {
            Button {
                withAnimation(motion ? .easeInOut(duration: 0.24) : nil) { expanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "powerplug")
                        .font(.title2.weight(.medium))
                        .foregroundStyle(on ? Color.toolboxTint : Color.secondary)
                        .frame(width: 30)
                        .accessibilityHidden(true)
                    if on {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                identity
                                Spacer(minLength: 0)
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text("协商上限").font(.footnote).foregroundStyle(.secondary)
                                    Text("\(watts) W").font(.body.weight(.semibold)).monospacedDigit()
                                        .foregroundStyle(.primary)
                                }
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                identity
                                Text("协商上限 \(watts) W").font(.subheadline).monospacedDigit()
                                    .foregroundStyle(.primary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        identity
                        Spacer(minLength: 0)
                    }
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PanelButtonStyle())
            .accessibilityIdentifier("toggle-adapter")
            .accessibilityValue(expanded ? "已展开" : "已收起")
            .accessibilityHint(expanded ? "收起握手信息" : "展开握手信息和诊断入口")

            if expanded {
                Divider()
                if on {
                    AdapterHandshake(reading: reading)
                } else {
                    Text(monitor.connected == false
                         ? "接入充电器后，这里会显示握手信息和协商档位。"
                         : "等待系统确认供电状态。可在详情中检查数据来源。")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                NavigationLink {
                    LiveAdapter(monitor: monitor, history: history)
                } label: {
                    HStack {
                        Text("充电头详情与诊断").font(.subheadline.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("open-adapter")
            }
        }
    }
}

private struct LiveAdapter: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var history: ChargeHistory

    var body: some View {
        AdapterView(reading: monitor.reading, note: $history.note, connected: monitor.connected == true,
                    estimate: monitor.path.estimate, limitedRail: monitor.limitedRail, percent: monitor.percent)
    }
}
