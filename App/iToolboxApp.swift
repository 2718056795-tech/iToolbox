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
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        TabView(selection: $selection) {
            ForEach(Page.allCases) { page in
                NavigationStack {
                    ScrollView {
                        VStack(spacing: 14) { content(for: page) }
                            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 22)
                            .modifier(TabEntrance())
                    }
                    .background(ToolboxBackdrop())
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
        .tint(Color.toolboxTint)
        .sheet(isPresented: $settings) { SettingsView(bridge: monitor.display) }
        .environment(\.dashboardMotionEnabled, phase == .active && !reduceMotion && !lowPower)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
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
                        ThermalOverview(temperature: monitor.reading.batteryCelsius, state: monitor.thermal)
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

private struct ThermalOverview: View {
    let temperature: Double?
    let state: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var figure = 35

    var body: some View {
        Panel {
            HStack(spacing: 8) {
                Image(systemName: "thermometer.medium").foregroundStyle(.secondary)
                Text("硬件温度").font(.headline)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
            layout {
                VStack(alignment: .leading, spacing: 5) {
                    Text("电池温度").font(.subheadline).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(decimal(temperature)).font(.system(size: figure, weight: .medium))
                            .monospacedDigit().rollingDigits(temperature)
                        Text("°C").font(.title3).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize { Divider().frame(height: 44) }
                VStack(alignment: .leading, spacing: 5) {
                    Text("系统热状态").font(.subheadline).foregroundStyle(.secondary)
                    Text(state).font(.title2.weight(.semibold))
                        .frame(minHeight: figure * 1.18, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
