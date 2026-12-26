import Charts
import CoreBluetooth
import SwiftUI

struct BluetoothView: View {
    @StateObject private var scanner = BLEScanner()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        List {
            Section {
                if scanner.requested {
                    ProgressView(scanner.status)
                } else {
                    Label(scanner.status, systemImage: "info.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button {
                    if scanner.requested { scanner.stop() } else { scanner.start() }
                } label: {
                    Label(scanner.requested ? "停止扫描" : "开始扫描",
                          systemImage: scanner.requested ? "stop.circle.fill" : "antenna.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
            } footer: {
                Text("只接收附近低功耗蓝牙设备的广播，不建立连接。每次扫描最多 60 秒，保留最先发现的 200 台设备。离开此页即清空。")
            }
            if !scanner.devices.isEmpty {
                Section {
                    ForEach(scanner.devices) { device in
                        DeviceSignalView(device: device)
                    }
                } header: {
                    Text("本次发现 \(scanner.devices.count) 台")
                } footer: {
                    Text("曲线按秒保留最后一次有效广播的信号强度（RSSI）。数值越大通常信号越强，受遮挡和发射功率等影响，无法准确换算距离。")
                }
            }
        }
        .toolboxList()
        .navigationTitle("蓝牙扫描")
        .onChange(of: phase) { _, value in
            if value == .background { scanner.stop() }
        }
        .onDisappear { scanner.clear() }
    }
}

private struct DeviceSignalView: View {
    let device: BLEDevice
    @ScaledMetric(relativeTo: .footnote) private var chartHeight: CGFloat = 72

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(verbatim: device.name).font(.headline)
            } icon: {
                Text("#\(device.number)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("设备 \(device.number)")
            }
            if let latest = device.samples.last {
                ViewThatFits(in: .horizontal) {
                    HStack { strength(latest); Spacer(); timestamp(latest) }
                    VStack(alignment: .leading) { strength(latest); timestamp(latest) }
                }
                .monospacedDigit()
                if device.samples.count > 1 {
                    Chart(device.samples) { point in
                        LineMark(
                            x: .value("观测时间", point.time),
                            y: .value("信号强度", point.rssi),
                            series: .value("连续采样", point.segment)
                        )
                        .symbol(.circle)
                        .symbolSize(10)
                        .foregroundStyle(Color.toolboxTint)
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
                    .frame(height: min(chartHeight, 120))
                    .accessibilityLabel("信号变化，单位 dBm")
                } else {
                    Text("仅有一个有效读数").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("设备未报告有效信号强度").foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func strength(_ latest: SignalReading) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(latest.rssi)").font(.title3.bold())
            Text("dBm").font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("最新信号强度")
        .accessibilityValue("\(latest.rssi) 分贝毫瓦")
    }

    private func timestamp(_ latest: SignalReading) -> some View {
        Text("最后采样 \(latest.time.formatted(date: .omitted, time: .standard))")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

private struct SignalReading: Identifiable {
    let time: Date
    let rssi: Int
    let segment: Int
    var id: Int { Int(time.timeIntervalSince1970) }
}

private struct BLEDevice: Identifiable {
    let id: UUID
    let number: Int
    var name = "未命名设备"
    var samples: [SignalReading] = []

    mutating func receive(name newName: String?, rssi: Int, at time: Date) {
        if let newName, !newName.isEmpty { name = newName }
        // Core Bluetooth returns 127 when signal strength is unavailable.
        guard (-127...20).contains(rssi) else { return }
        let previous = samples.last
        let gap = previous.map { time.timeIntervalSince($0.time) > 5 } ?? false
        let segment = (previous?.segment ?? 0) + (gap ? 1 : 0)
        let point = SignalReading(time: time, rssi: rssi, segment: segment)
        if previous?.id == point.id { samples.removeLast() }
        samples.append(point)
        if samples.count > 60 { samples.removeFirst() }
    }
}

// The manager and its delegate, including the UI publication timer, use the main queue.
private final class BLEScanner: NSObject, ObservableObject, CBCentralManagerDelegate {
    @Published private(set) var devices: [BLEDevice] = []
    @Published private(set) var requested = false
    @Published private(set) var status = "点击开始扫描后，系统可能请求蓝牙权限。"
    private var central: CBCentralManager?
    private var buffer: [UUID: BLEDevice] = [:]
    private var timer: Timer?

    func start() {
        guard !requested else { return }
        guard PermissionPurpose.has("NSBluetoothAlwaysUsageDescription") else {
            status = "应用或容器缺少蓝牙权限说明，无法扫描。请更换支持蓝牙的安装环境。"
            return
        }
        switch CBCentralManager.authorization {
        case .denied, .restricted:
            status = "蓝牙权限未获允许，请检查系统设置中的隐私与安全性或设备限制。"
            return
        default: break
        }
        buffer.removeAll()
        devices = []
        status = "等待蓝牙就绪…"
        requested = true
        // A manager that never leaves .unknown must also be stoppable by
        // the deadline. Common mode keeps the timer running during scrolling.
        let started = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
            guard let self, self.requested else { timer.invalidate(); return }
            let scanning = self.central?.isScanning == true
            if ProcessInfo.processInfo.systemUptime - started >= 60 {
                self.stop(scanning ? nil : "等待蓝牙就绪超时，请检查蓝牙开关和权限后重试。")
            } else if scanning {
                self.publish()
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        central = CBCentralManager(delegate: self, queue: .main, options: [
            CBCentralManagerOptionShowPowerAlertKey: false
        ])
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard self.central === central, requested else { return }
        switch central.state {
        case .poweredOn:
            guard !central.isScanning else { return }
            central.scanForPeripherals(withServices: nil, options: [
                CBCentralManagerScanOptionAllowDuplicatesKey: true
            ])
            status = "正在扫描附近的设备…"
        case .unknown: status = "等待蓝牙就绪…"
        case .poweredOff: stop("蓝牙已关闭。请在设置中打开蓝牙后重试。")
        case .unauthorized: stop("未获得蓝牙权限，请检查系统蓝牙隐私设置。")
        case .unsupported: stop("当前设备不支持低功耗蓝牙扫描。")
        case .resetting: stop("系统蓝牙正在重置，请稍后重试。")
        @unknown default: stop("蓝牙暂时不可用。")
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard self.central === central, requested else { return }
        let id = peripheral.identifier
        if buffer[id] == nil {
            guard buffer.count < 200 else { return }
            buffer[id] = BLEDevice(id: id, number: buffer.count + 1)
        }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        buffer[id]?.receive(name: name, rssi: RSSI.intValue, at: Date())
    }

    private func publish() {
        devices = buffer.values.sorted { $0.number < $1.number }
    }

    func stop(_ reason: String? = nil) {
        guard requested else { return }
        requested = false
        timer?.invalidate()
        timer = nil
        if let central, central.state == .poweredOn { central.stopScan() }
        central?.delegate = nil
        central = nil
        publish()
        status = reason ?? (devices.isEmpty ? "扫描结束，未发现设备。" : "扫描结束，显示本次记录。")
    }

    func clear() {
        stop()
        buffer.removeAll()
        devices = []
    }
}
