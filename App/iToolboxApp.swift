import SwiftUI

@main
struct ToolboxApp: App {
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = 0
    @StateObject private var monitor = Monitor()

    init() {
        // Only discard documents staged by the previous process.
        let scratch = DocumentDisk.scratch
        let previous = scratch.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        if (try? FileManager.default.moveItem(at:scratch, to:previous)) != nil {
            Task.detached(priority:.utility) { DocumentDisk.clean(previous) }
        }
    }

    var body: some Scene {
        WindowGroup {
            ToolboxTabs(monitor: monitor)
                .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
                .task(id: phase == .background) {
                    if phase == .background { monitor.pause() }
                    else { await monitor.run() }
                }
                .task {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        if Date().timeIntervalSince(monitor.now) > 3 && monitor.hasSample {
                            monitor.pause()
                        }
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in
                    monitor.batteryStateChanged()
                }
        }
    }
}

private enum ToolboxTab: String {
    case charge = "充电", files = "文件", tools = "工具"
}

private struct TabActivityKey: EnvironmentKey {
    static let defaultValue: () -> Bool = { true }
}

private extension EnvironmentValues {
    var tabIsActive: () -> Bool {
        get { self[TabActivityKey.self] }
        set { self[TabActivityKey.self] = newValue }
    }
}

/// Leaving a tab hides its stack. Only a real exit should stop the local
/// conversion. Hardware scans and LAN sharing deliberately always stop.
private struct ExitTool: ViewModifier {
    @Environment(\.tabIsActive) private var isActive
    let action: () -> Void

    func body(content: Content) -> some View {
        content.onDisappear { if isActive() { action() } }
    }
}

extension View {
    func onExitTool(_ action: @escaping () -> Void) -> some View {
        modifier(ExitTool(action: action))
    }
}

private struct ToolboxTabs: View {
    // Only the panels that show live readings observe the one-second sampling updates.
    let monitor: Monitor
    @State private var selection = ToolboxTab.charge
    @State private var settings = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        TabView(selection: $selection) {
            page(.charge, icon: "bolt.fill") {
                ToolboxScrollPage {
                    Panel {
                        PowerPanel(monitor: monitor)
                        Divider()
                        AdapterPanel(monitor: monitor, history: monitor.history)
                    }
                    HardwareView(monitor: monitor)
                    HistorySection(history: monitor.history)
                }
            }
            page(.files, icon: "folder.fill") {
                FileToolsView()
            }
            page(.tools, icon: "wrench.and.screwdriver.fill") {
                ToolsView()
            }
        }
        .tint(Color.toolboxTint)
        .sheet(isPresented: $settings) { SettingsView(bridge: monitor.display) }
        .environment(\.dashboardMotionEnabled, phase == .active && !reduceMotion && !lowPower)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    // Each tab owns a persistent stack with an Apple-native large title.
    // Keeping ScrollView inside each tab view lets .searchable attach outside
    // the scroll view so UIKit drives smooth collapse and pull-down bounce.
    private func page<Content: View>(_ tab: ToolboxTab, icon: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .navigationTitle(tab.rawValue)
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { settings = true } label: {
                            Label("设置", systemImage: "gearshape")
                        }.accessibilityIdentifier("open-settings")
                    }
                }
        }
        .environment(\.tabIsActive, { selection == tab })
        .tabItem { Label(tab.rawValue, systemImage: icon) }
        .tag(tab)
    }
}

struct ToolboxScrollPage<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(spacing: 20, content: content)
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
                #if DEBUG && targetEnvironment(simulator)
                // Exercise compact content on the same deterministic test phone.
                .frame(maxWidth: ProcessInfo.processInfo.arguments.contains("-itb-narrow-fixture") ? 320 : .infinity)
                #endif
        }
        .scrollBounceBehavior(.always, axes: .vertical)
        .background(ToolboxBackdrop())
    }
}
