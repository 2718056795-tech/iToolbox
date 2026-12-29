import SwiftUI
#if STANDALONE
import ActivityKit
import UIKit
import WidgetKit
#endif

@MainActor
final class DisplayBridge: ObservableObject {
    #if STANDALONE
    private static let preference = "showWidgetSnapshot"
    // Some sideloaders remove embedded extensions while re-signing the host.
    private let widgetExtension: Bundle? = {
        let bundle = Bundle.main
        let guestMarker = bundle.bundleURL.appendingPathComponent("LCAppInfo.plist")
        guard !FileManager.default.fileExists(atPath: guestMarker.path),
              let plugins = bundle.builtInPlugInsURL,
              let widget = Bundle(url: plugins.appendingPathComponent("ToolboxWidget.appex")),
              let executable = widget.executableURL,
              FileManager.default.fileExists(atPath: executable.path) else { return nil }
        return widget
    }()
    var extensionInstalled: Bool { widgetExtension != nil }
    var activityDeclared: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool) == true
    }
    @Published private(set) var activityAllowed = false
    @Published private(set) var widgetAvailable = false
    @Published private(set) var hasSnapshot = false
    @Published private(set) var hasLivePower = false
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
        refreshAvailability()
        live = Activity<DisplayAttributes>.activities.first
        activityEnabled = live != nil
        widgetEnabled = widgetAvailable && UserDefaults.standard.bool(forKey: Self.preference)
        #endif
    }

    func update(watts: Double?, paused: Bool) {
        #if STANDALONE
        guard extensionInstalled else { return }
        let now = Date()
        // Losing or regaining input while the app is open must also bypass
        // throttling. Otherwise a disconnected adapter can keep showing watts.
        let availabilityChanged = !paused && (sample?.watts == nil) != (watts == nil)
        let transition = sample?.paused != paused || availabilityChanged
        if paused {
            // Do not refresh the measurement time when monitoring stops.
            sample?.paused = true
        } else {
            sample = DisplaySnapshot(updatedAt: now, watts: watts, paused: false)
        }
        guard let sample else { return }
        if !hasSnapshot { hasSnapshot = true }
        let hasLivePower = !sample.paused && sample.watts != nil
        if self.hasLivePower != hasLivePower { self.hasLivePower = hasLivePower }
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
        if widgetEnabled && widgetAvailable && (transition || abs(now.timeIntervalSince(lastWidgetWrite)) >= 60) {
            saveWidget(sample)
        }
        #endif
    }

    #if STANDALONE
    func refreshAvailability() {
        guard extensionInstalled else { return }
        activityAllowed = activityDeclared && ActivityAuthorizationInfo().areActivitiesEnabled
        let group = Bundle.main.object(forInfoDictionaryKey: "SharedGroup") as? String
        let extensionGroup = widgetExtension?.object(forInfoDictionaryKey: "SharedGroup") as? String
        widgetAvailable = group != nil && group == extensionGroup && DisplaySnapshot.sharedFile != nil
        if !widgetAvailable { widgetEnabled = false }
    }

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
        refreshAvailability()
        guard activityAllowed else {
            activityIssue = "系统未允许实时活动，请检查系统设置和签名能力。"
            return
        }
        guard let sample, !sample.paused, sample.watts != nil else {
            activityIssue = "接入电源并获得前台输入功率后可开启。"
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
        refreshAvailability()
        guard widgetAvailable else {
            widgetIssue = "请检查应用与扩展的签名和 App Group。"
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
            widgetIssue = nil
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

#if STANDALONE
struct DisplaySection: View {
    @ObservedObject var bridge: DisplayBridge
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Section {
            if bridge.extensionInstalled {
                if bridge.activityAllowed || bridge.activityEnabled {
                    Toggle("锁屏与灵动岛实时活动", isOn: Binding(
                        get: { bridge.activityEnabled }, set: { bridge.setActivity($0) }
                    ))
                    .disabled(!bridge.activityEnabled && !bridge.hasLivePower)
                    if !bridge.activityEnabled && !bridge.hasLivePower {
                        Text("接入电源并获得前台输入功率后可开启。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else if bridge.activityDeclared {
                    Text("系统当前未允许实时活动。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        Link("打开系统设置", destination: url)
                    }
                } else {
                    Text("此安装包没有声明实时活动支持。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let issue = bridge.activityIssue { Text(issue).foregroundStyle(Color.toolboxWarning) }
                if bridge.widgetAvailable {
                    Toggle("更新桌面小组件", isOn: Binding(
                        get: { bridge.widgetEnabled }, set: { bridge.setWidget($0) }
                    ))
                    .disabled(!bridge.widgetEnabled && !bridge.hasSnapshot)
                    if !bridge.widgetEnabled && !bridge.hasSnapshot {
                        Text("等待首次前台采样后即可开启。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    Text("无法使用桌面小组件。请为应用和扩展配置同一个 App Group 后重新签名。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let issue = bridge.widgetIssue { Text(issue).foregroundStyle(Color.toolboxWarning) }
            } else {
                Label("此运行环境未加载系统显示扩展。独立安装时请保留并签名扩展。", systemImage: "info.circle")
            }
        } header: {
            Text("系统显示")
        } footer: {
            if bridge.extensionInstalled && (bridge.activityAllowed || bridge.widgetAvailable) {
                Text("开启后显示输入功率和采样时间。进入后台后暂停采样，系统决定刷新时间。")
                if bridge.widgetAvailable { Text("长按主屏幕可添加 iToolbox 小组件。") }
                if bridge.activityAllowed { Text("灵动岛仅限支持的设备。") }
            }
        }
        .onAppear { bridge.refreshAvailability() }
        .onChange(of: phase) { if phase == .active { bridge.refreshAvailability() } }
    }
}
#endif
