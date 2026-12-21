import SwiftUI
import Charts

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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let start = end.addingTimeInterval(-seconds)
        let points = trace.points.filter { $0.time >= start }
        let upper = max(1, (points.map(\.value).max() ?? 1) * 1.12)
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("时间", point.time), y: .value("数值", point.value),
                         series: .value("区间", point.segment), stacking: .unstacked)
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.01)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("时间", point.time), y: .value("数值", point.value),
                         series: .value("区间", point.segment))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
            }
            if let latest = points.last, end.timeIntervalSince(latest.time) < 1 {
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
        .animation(reduceMotion ? nil : .linear(duration: 0.22), value: end)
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
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(color)
            Text(title).font(.headline)
            if link { Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary) }
        }
    }
}

struct PowerPanel: View {
    @ObservedObject var monitor: Monitor
    var link: Bool = false
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 46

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
                CardTitle(title: "充电功率", icon: "bolt.fill", color: .green, link: link)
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
                    Image(systemName: "powerplug.fill").font(.title2)
                        .foregroundStyle(.teal).frame(width: 44, height: 48)
                        .background(.teal.opacity(0.11), in: RoundedRectangle(cornerRadius: 14))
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
        }.buttonStyle(.plain)
        .accessibilityIdentifier("open-adapter")
    }
}

private struct LiveAdapter: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var history: ChargeHistory

    var body: some View {
        AdapterView(reading: monitor.reading, note: $history.note, connected: monitor.connected == true)
    }
}

struct NetworkPanel: View {
    @ObservedObject var monitor: Monitor
    var link = false
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        Panel {
            HStack {
                CardTitle(title: "实时网速", icon: "waveform.path.ecg", color: .blue, link: link)
                Spacer()
                Text("近 60 秒").font(.caption).foregroundStyle(.secondary)
            }
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 18))
            layout {
                column(true, color: .blue)
                column(false, color: .purple)
            }
        }
    }

    private func column(_ down: Bool, color: Color) -> some View {
        let speed = monitor.rate.map { (down ? $0.download : $0.upload) / 1e6 }
        return VStack(alignment: .leading, spacing: 6) {
            Label(down ? "下载" : "上传", systemImage: down ? "arrow.down" : "arrow.up")
                .font(.subheadline).foregroundStyle(color)
            ResponsiveRow {
                Text(decimal(speed, digits: 2)).font(.title2.bold()).monospacedDigit()
                Text("MB/s").font(.caption).foregroundStyle(.secondary)
            }
            Trend(trace: down ? monitor.down : monitor.up, end: monitor.now,
                  color: color, seconds: 60, height: 46)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
