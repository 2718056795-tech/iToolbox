import SwiftUI

@main
struct ToolboxApp: App {
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = 0
    @StateObject private var monitor = Monitor()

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

private struct ToolboxTabs: View {
    // Only the panels that show live readings observe the one-second sampling updates.
    let monitor: Monitor
    @State private var settings = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        TabView {
            page("充电", icon: "bolt.fill") {
                PowerPanel(monitor: monitor)
                AdapterPanel(monitor: monitor, history: monitor.history)
                HistorySection(history: monitor.history)
            }
            page("硬件", icon: "thermometer.medium") {
                HardwareView(monitor: monitor)
            }
            page("工具", icon: "briefcase.fill") {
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

    // Each tab owns a persistent stack. A fixed-height bar keeps its top inset stable on return.
    private func page<Content: View>(_ title: String, icon: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14, content: content)
                    .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 22)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .vertical)
            .background(ToolboxBackdrop())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { settings = true } label: {
                        Label("设置", systemImage: "gearshape")
                    }.accessibilityIdentifier("open-settings")
                }
            }
        }
        .tabItem { Label(title, systemImage: icon) }
    }
}
