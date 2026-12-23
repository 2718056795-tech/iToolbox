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

private struct TabEntrance: ViewModifier {
    @Environment(\.dashboardMotionEnabled) private var motion
    @State private var appeared = false

    func body(content: Content) -> some View {
        content
            .offset(y: motion && !appeared ? 8 : 0)
            .opacity(motion && !appeared ? 0.82 : 1)
            .onAppear {
                withAnimation(motion ? .easeOut(duration: 0.24) : nil) { appeared = true }
            }
            .onDisappear { appeared = false }
    }
}

private enum Page: String, CaseIterable, Identifiable {
    case home = "总览", charge = "充电", hardware = "硬件", tools = "工具"
    var id: Self { self }
    var icon: String {
        switch self {
        case .home: "square.grid.2x2"
        case .charge: "bolt.fill"
        case .hardware: "thermometer.medium"
        case .tools: "briefcase.fill"
        }
    }
}

private struct ToolboxTabs: View {
    @ObservedObject var monitor: Monitor
    @State private var selection: Page = .home
    @State private var settings = false
    @AppStorage("layout") private var layout = ""
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        TabView(selection: $selection) {
            ForEach(Page.allCases) { page in
                NavigationStack {
                    ScrollView {
                        VStack(spacing: 13) { content(for: page) }
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .modifier(TabEntrance())
                    }
                    .background(backdrop.ignoresSafeArea())
                    .navigationTitle(page.rawValue)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { settings = true } label: {
                                Label("设置", systemImage: "gearshape")
                            }.accessibilityIdentifier("open-settings")
                        }
                    }
                }
                .tabItem { Label(page.rawValue, systemImage: page.icon) }
                .tag(page)
            }
        }
        .sheet(isPresented: $settings) { SettingsView(bridge: monitor.display) }
        .environment(\.dashboardMotionEnabled, phase == .active && !reduceMotion && !lowPower)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private var backdrop: some View {
        let dark = scheme == .dark
        return LinearGradient(colors: [
            dark ? Color(red: 0.06, green: 0.14, blue: 0.17) : .cyan.opacity(0.10),
            Color(uiColor: .systemGroupedBackground),
            dark ? .indigo.opacity(0.15) : .indigo.opacity(0.09)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    @ViewBuilder private func content(for page: Page) -> some View {
        switch page {
        case .home:
            let cards = Layout(stored: layout).visible
            if cards.isEmpty {
                ContentUnavailableView {
                    Label("首页未显示卡片", systemImage: "square.grid.2x2")
                } actions: {
                    Button("选择卡片") { settings = true }.buttonStyle(.borderedProminent)
                }
            }
            ForEach(cards) { card in
                switch card {
                case .power:
                    Button { selection = .charge } label: {
                        PowerPanel(monitor: monitor, link: true)
                    }.buttonStyle(PanelButtonStyle())
                case .adapter:
                    AdapterPanel(monitor: monitor, history: monitor.history)
                case .heat:
                    Button { selection = .hardware } label: {
                        Panel {
                            ResponsiveRow {
                                CardTitle(title: "硬件温度", icon: "thermometer.medium", color: .purple, link: true)
                                Spacer()
                                Text("电池 \(decimal(monitor.reading.batteryCelsius)) °C · \(monitor.thermal)")
                                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                    }.buttonStyle(PanelButtonStyle())
                }
            }
        case .charge:
            PowerPanel(monitor: monitor)
            AdapterPanel(monitor: monitor, history: monitor.history)
            HistorySection(history: monitor.history)
        case .hardware:
            HardwareView(monitor: monitor)
        case .tools:
            ToolsView()
        }
    }
}
