import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ToolboxWidgets: WidgetBundle {
    var body: some Widget {
        PowerWidget()
        PowerActivity()
    }
}

private extension DisplaySnapshot {
    var powerText: String {
        guard let watts else { return "—" }
        return watts.formatted(.number.precision(.fractionLength(1)))
    }

    var batteryText: String {
        guard let percent else { return "—" }
        return (approximate == false ? "" : "约 ") + "\(percent)%"
    }

    var timeText: String {
        if Calendar.current.isDateInToday(updatedAt) {
            return updatedAt.formatted(.dateTime.hour().minute().second())
        }
        return updatedAt.formatted(.dateTime.month().day().hour().minute())
    }
}

private struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: DisplaySnapshot?
}

private struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: nil)
    }

    private func latest() -> SnapshotEntry {
        let snapshot = DisplaySnapshot.sharedFile.flatMap { url -> DisplaySnapshot? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(DisplaySnapshot.self, from: data)
        }
        return SnapshotEntry(date: Date(), snapshot: snapshot)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(latest())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let current = latest()
        var entries = [current]
        if let snapshot = current.snapshot, !snapshot.paused, snapshot.widgetExpiry > current.date {
            // A second entry marks old samples paused even after the app is terminated.
            entries.append(SnapshotEntry(date: snapshot.widgetExpiry, snapshot: snapshot))
        }
        completion(Timeline(entries: entries, policy: .after(current.date.addingTimeInterval(900))))
    }
}

private struct PowerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: DisplaySnapshot.widgetKind, provider: SnapshotProvider()) { entry in
            VStack(alignment: .leading, spacing: 5) {
                Label("iToolbox", systemImage: "bolt.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                Spacer(minLength: 1)
                if let reading = entry.snapshot {
                    let paused = reading.paused || entry.date >= reading.widgetExpiry
                    Text("\(reading.powerText) W")
                        .font(.title.bold()).monospacedDigit()
                    Text("电量 \(reading.batteryText)").font(.subheadline)
                    Spacer(minLength: 1)
                    Text(paused ? "已暂停" : "最近采样").font(.caption.bold())
                    Text(reading.timeText).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("暂无共享快照").font(.subheadline.bold())
                    Text("请在设置中开启更新并检查签名。").font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .minimumScaleFactor(0.75)
            .containerBackground(for: .widget) {
                LinearGradient(colors: [Color.green.opacity(0.13), Color.primary.opacity(0.03)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .configurationDisplayName("充电快照")
        .description("查看最近一次采样的输入功率、电量和时间。")
        .supportedFamilies([.systemSmall])
    }
}

private struct PowerActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DisplayAttributes.self) { context in
            let reading = context.state
            let paused = reading.paused || context.isStale
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("iToolbox", systemImage: paused ? "pause.circle.fill" : "bolt.fill")
                    Spacer()
                    Text(paused ? "已暂停" : "最近采样")
                    Text(reading.timeText).foregroundStyle(.secondary)
                }
                .font(.caption)
                HStack {
                    Text("输入 \(reading.powerText) W").foregroundStyle(.green)
                    Spacer()
                    Text("电量 \(reading.batteryText)")
                }
                .font(.title3.bold()).monospacedDigit()
            }
            .padding()
            .minimumScaleFactor(0.75)
        } dynamicIsland: { context in
            let reading = context.state
            let paused = reading.paused || context.isStale
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("\(reading.powerText) W", systemImage: "bolt.fill")
                        .foregroundStyle(.green).monospacedDigit()
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("电量 \(reading.batteryText)").monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Text("iToolbox")
                        Spacer()
                        Text(paused ? "已暂停" : "最近采样")
                        Text(reading.timeText).foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }
            } compactLeading: {
                Image(systemName: paused ? "pause.fill" : "bolt.fill").foregroundStyle(.green)
            } compactTrailing: {
                Text(paused ? "已暂停" : "\(reading.powerText)W")
                    .font(.caption.bold()).monospacedDigit()
            } minimal: {
                Image(systemName: paused ? "pause.fill" : "bolt.fill").foregroundStyle(.green)
            }
        }
    }
}
