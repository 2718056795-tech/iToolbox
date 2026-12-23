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
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(scheme == .dark ? Color(red: 0.097, green: 0.121, blue: 0.16) : .white,
                        in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.primary.opacity(0.05)))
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
    @Environment(\.dashboardMotionEnabled) private var motion

    var body: some View {
        let start = end.addingTimeInterval(-seconds)
        let points = trace.points.filter { $0.time >= start }
        let upper = max(1, (points.map(\.value).max() ?? 1) * 1.12)
        let latest = points.last.flatMap { end.timeIntervalSince($0.time) < 1 ? $0 : nil }
        // Do not move the last marker across a disconnect or a missing sample.
        let continuous = points.count >= 2 && latest?.segment == points[points.count - 2].segment
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("时间", point.time), y: .value("数值", point.value),
                         series: .value("区间", point.segment), stacking: .unstacked)
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.01)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("时间", point.time), y: .value("数值", point.value),
                         series: .value("区间", point.segment))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let latest {
                PointMark(x: .value("时间", latest.time), y: .value("数值", latest.value))
                    .foregroundStyle(color).symbolSize(25)
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: min(0, points.map(\.value).min() ?? 0)...upper)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [2, 4]))
                if scale { AxisValueLabel() }
            }
        }
        .frame(height: height)
        .animation(motion && continuous ? .easeInOut(duration: 0.36) : nil, value: end)
        .overlay {
            if points.isEmpty {
                Text("暂无读数").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct CardTitle: View {
    let title: String
    let icon: String
    let color: Color
    var link = false
    var pulse = 0
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(color).symbolEffect(.bounce, value: pulse)
            Text(title).font(.headline)
            if link { Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary) }
        }
    }
}

struct PowerPanel: View {
    @ObservedObject var monitor: Monitor
    var link: Bool = false
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 46
    @Environment(\.dashboardMotionEnabled) private var motion
    @State private var plugPulse = 0

    private var batteryIcon: String {
        guard let percent = monitor.percent else { return "battery.0percent" }
        switch percent {
        case 88...: return "battery.100percent"
        case 63...: return "battery.75percent"
        case 38...: return "battery.50percent"
        case 13...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    var body: some View {
        let on = monitor.connected == true
        let power = monitor.reading
        Panel {
            ResponsiveRow {
                CardTitle(title: "充电功率", icon: "bolt.fill", color: .green, link: link, pulse: plugPulse)
                Spacer()
                Label(monitor.percent.map { "\($0)%" } ?? "—", systemImage: batteryIcon)
                    .font(.subheadline.bold()).monospacedDigit().foregroundStyle(.green)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.green.opacity(0.11), in: Capsule())
            }
            ResponsiveRow {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(decimal(on ? power.watts : nil))
                        .font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit()
                        .rollingDigits(on ? power.watts : nil)
                    Text("W").font(.title2).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(decimal(on ? power.volts : nil, digits: 2)) V × \(decimal(on ? power.amps : nil, digits: 2)) A")
                        .font(.subheadline.weight(.medium)).monospacedDigit()
                    Text(monitor.supply).font(.caption).foregroundStyle(.secondary)
                }
            }
            Trend(trace: monitor.power, end: monitor.now, color: .green, height: 78, scale: true)
            HStack {
                Text("5 分钟前")
                Spacer()
                Text("现在")
            }.font(.caption).foregroundStyle(.secondary)
            if on && power.watts == nil {
                Text("未同时读到手机输入端的电压和电流，无法计算功率。")
                    .font(.footnote).foregroundStyle(.secondary)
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

    var body: some View {
        let on = monitor.connected == true
        let power = monitor.reading
        NavigationLink {
            LiveAdapter(monitor: monitor, history: history)
        } label: {
            Panel {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("充电头识别").font(.headline)
                        Text(on ? (power.identity ?? "未识别品牌与型号") : monitor.supply)
                            .font(.subheadline).foregroundStyle(.secondary)
                        if on {
                            Text("协商上限 \(decimal(power.negotiatedWatts)) W")
                                .font(.caption.bold()).foregroundStyle(.teal)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
                }
            }
        }.buttonStyle(PanelButtonStyle())
        .accessibilityIdentifier("open-adapter")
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
