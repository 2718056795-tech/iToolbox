import SwiftUI
#if STANDALONE
import ActivityKit
import WidgetKit
#endif

@MainActor
final class DisplayBridge: ObservableObject {
    #if STANDALONE
    private static let preference = "showWidgetSnapshot"
    // Some sideloaders remove embedded extensions while re-signing the host.
    let extensionInstalled = Bundle.main.builtInPlugInsURL.map {
        FileManager.default.fileExists(atPath: $0.appendingPathComponent("ToolboxWidget.appex").path)
    } ?? false
    @Published private(set) var activityEnabled = false
    @Published private(set) var widgetEnabled = false
    @Published private(set) var activityIssue: String?
    @Published private(set) var widgetIssue: String?
    private var live: Activity<DisplayAttributes>?
    private var sample: DisplaySnapshot?
    private var lastWidgetWrite = Date.distantPast
    private var lastLiveUpdate = Date.distantPast
    #endif

    init() {
        #if STANDALONE
        guard extensionInstalled else { return }
        live = Activity<DisplayAttributes>.activities.first
        activityEnabled = live != nil
        widgetEnabled = UserDefaults.standard.bool(forKey: Self.preference)
        #endif
    }

    func update(watts: Double?, level: BatteryLevel?, paused: Bool) {
        #if STANDALONE
        guard extensionInstalled else { return }
        let now = Date()
        // Losing or regaining input while the app is open must also bypass
        // throttling. Otherwise a disconnected adapter can keep showing watts.
        let availabilityChanged = !paused && (sample?.watts == nil) != (watts == nil)
        let chargeChanged = !paused && (sample?.percent != level?.percent || sample?.approximate != level?.approximate)
        let transition = sample?.paused != paused || availabilityChanged || chargeChanged
        if paused {
            // Do not refresh the measurement time when monitoring stops.
            sample?.paused = true
        } else {
            sample = DisplaySnapshot(updatedAt: now, watts: watts, percent: level?.percent, paused: false,
                                     approximate: level?.approximate)
        }
        guard let sample else { return }
        if let live {
            switch live.activityState {
            case .dismissed, .ended:
                self.live = nil
                activityEnabled = false
            default:
                if transition || abs(now.timeIntervalSince(lastLiveUpdate)) >= 15 {
                    lastLiveUpdate = now
                    let content = activityContent(sample)
                    Task { await live.update(content) }
                }
            }
        }
        if widgetEnabled && (transition || abs(now.timeIntervalSince(lastWidgetWrite)) >= 60) {
            saveWidget(sample)
        }
        #endif
    }

    #if STANDALONE
    private func activityContent(_ sample: DisplaySnapshot) -> ActivityContent<DisplaySnapshot> {
        ActivityContent(state: sample, staleDate: sample.paused ? nil : sample.activityExpiry)
    }

    func setActivity(_ enabled: Bool) {
        activityIssue = nil
        if !enabled {
            activityEnabled = false
            if let live {
                self.live = nil
                Task { await live.end(nil, dismissalPolicy: .immediate) }
            }
            return
        }
        guard live == nil else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            activityIssue = "系统未允许实时活动，请检查系统设置和签名能力。"
            return
        }
        guard let sample, !sample.paused else {
            activityIssue = "正在等待前台采样，请稍后再试。"
            return
        }
        do {
            live = try Activity.request(attributes: DisplayAttributes(),
                                        content: activityContent(sample), pushType: nil)
            activityEnabled = true
            lastLiveUpdate = Date()
        } catch {
            activityIssue = "实时活动启动失败。\(error.localizedDescription)"
        }
    }

    func setWidget(_ enabled: Bool) {
        widgetIssue = nil
        guard enabled else {
            widgetEnabled = false
            UserDefaults.standard.set(false, forKey: Self.preference)
            if let file = DisplaySnapshot.sharedFile, FileManager.default.fileExists(atPath: file.path) {
                do { try FileManager.default.removeItem(at: file) }
                catch { widgetIssue = "更新已停用，无法清除旧快照。请检查共享容器权限。" }
            }
            WidgetCenter.shared.reloadTimelines(ofKind: DisplaySnapshot.widgetKind)
            return
        }
        guard let sample else {
            widgetIssue = "正在等待前台采样，请稍后再试。"
            return
        }
        saveWidget(sample)
    }

    private func saveWidget(_ sample: DisplaySnapshot) {
        do {
            guard let file = DisplaySnapshot.sharedFile else { throw CocoaError(.fileWriteNoPermission) }
            let data = try JSONEncoder().encode(sample)
            try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            if !widgetEnabled {
                widgetEnabled = true
                UserDefaults.standard.set(true, forKey: Self.preference)
            }
            lastWidgetWrite = Date()
            WidgetCenter.shared.reloadTimelines(ofKind: DisplaySnapshot.widgetKind)
        } catch {
            widgetEnabled = false
            UserDefaults.standard.set(false, forKey: Self.preference)
            widgetIssue = "无法写入快照，请检查应用和扩展是否使用同一 App Group 及对应签名。"
        }
    }
    #endif
}

struct DisplaySection: View {
    @ObservedObject var bridge: DisplayBridge

    var body: some View {
        Section {
            #if STANDALONE
            if bridge.extensionInstalled {
                Toggle("锁屏与灵动岛实时活动", isOn: Binding(
                    get: { bridge.activityEnabled }, set: { bridge.setActivity($0) }
                ))
                if let issue = bridge.activityIssue { Text(issue).foregroundStyle(.orange) }
                Toggle("更新桌面小组件", isOn: Binding(
                    get: { bridge.widgetEnabled }, set: { bridge.setWidget($0) }
                ))
                if let issue = bridge.widgetIssue { Text(issue).foregroundStyle(.orange) }
            } else {
                Label("未找到小组件扩展，请在重签和安装时保留扩展。", systemImage: "exclamationmark.triangle")
            }
            #else
            Label("当前为无扩展兼容版", systemImage: "square.stack.3d.up")
            #endif
        } header: {
            Text("系统显示")
        } footer: {
            #if STANDALONE
            Text("开启后会在对应位置显示功率、电量及采样时间。请长按桌面添加 iToolbox 小组件。灵动岛仅限支持的设备。进入后台后暂停采样，系统决定刷新时间。")
            #else
            Text("实时活动和桌面小组件需要带扩展的独立安装版。主应用和扩展均需签名，小组件还需匹配的 App Group。")
            #endif
        }
    }
}
