import Foundation
import Combine
import Network

@MainActor
final class NetworkChecksModel: ObservableObject {
    enum Check { case exit, speed, wifi }
    @Published private(set) var running: Check?
    @Published private(set) var progress = [Check: String]()
    @Published private(set) var exits = [NetworkFamily: NetworkExit]()
    @Published private(set) var history = NetworkExitHistory()
    @Published private(set) var storageWarning: String?
    @Published private(set) var comparison = [NetworkService.Phase: NetworkComparison]()
    @Published private(set) var stability = NetworkStability()

    private var task: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var wifiAvailable = false
    private let folder = URL.applicationSupportDirectory.appendingPathComponent("Network", isDirectory: true)
    private var file: URL { folder.appendingPathComponent("exits.json") }

    init() {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            history = try JSONDecoder().decode(NetworkExitHistory.self, from: Data(contentsOf: file))
        } catch {
            storageWarning = "无法读取本机的出口记录。"
        }
    }

    func watchPath() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            let wifi = path.status == .satisfied && path.usesInterfaceType(.wifi)
            Task { @MainActor in
                guard let self, let monitor, self.pathMonitor === monitor else { return }
                self.wifiAvailable = wifi
                if self.running == .wifi { self.stability.pathChanged(available: wifi) }
            }
        }
        pathMonitor = monitor
        monitor.start(queue: .main)
    }

    func leave() {
        stop()
        pathMonitor?.cancel()
        pathMonitor = nil
        wifiAvailable = false
    }

    func stop() {
        task?.cancel()
        task = nil
        if let running { progress[running] = "已停止" }
        running = nil
    }

    func start(_ check: Check) {
        guard running == nil else { return }
        if check == .wifi && !wifiAvailable {
            stability = NetworkStability()
            progress[.wifi] = "请连接可用的 Wi-Fi 后重试。"
            return
        }
        running = check
        task = Task {
            guard !Task.isCancelled else { return }
            let service = NetworkService(wifiOnly: check == .wifi)
            defer { service.close() }
            switch check {
            case .exit: await lookup(service)
            case .speed: await measure(service)
            case .wifi: await checkStability(service)
            }
            guard !Task.isCancelled else { return }
            running = nil
            task = nil
        }
    }

    func clearHistory() {
        do {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            history = NetworkExitHistory()
            exits = [:]
            progress[.exit] = nil
            storageWarning = nil
        } catch {
            storageWarning = "清除失败，请稍后重试。"
        }
    }

    private func save() {
        do {
            var directory = folder
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try directory.setResourceValues(attributes)
            try JSONEncoder().encode(history).write(to: file, options: [.atomic, .completeFileProtection])
            storageWarning = nil
        } catch {
            storageWarning = "本次出口记录未能保存到本机。"
        }
    }

    private func lookup(_ service: NetworkService) async {
        exits = [:]
        progress[.exit] = "正在查询…"
        async let v4 = service.lookup(.v4)
        async let v6 = service.lookup(.v6)
        let results = await [v4, v6]
        guard !Task.isCancelled else { return }
        for result in results.compactMap({ $0 }) {
            exits[result.family] = result
            history.add(result)
        }
        if !exits.isEmpty { save() }
        progress[.exit] = exits.count == 2 ? nil : "未返回的地址可能暂不可达，或查询服务受限。"
    }

    private func measure(_ service: NetworkService) async {
        comparison = [:]
        for phase in NetworkService.Phase.allCases {
            progress[.speed] = "测量\(phase.rawValue)延迟…"
            let result = try? await service.measure(phase)
            guard !Task.isCancelled else { return }
            comparison[phase] = result
        }
        let sufficient = comparison.count == 3 && comparison.values.allSatisfy { $0.samples > 0 }
        progress[.speed] = sufficient ? "测量结束" : "部分结果缺失，可能是请求失败或传输太快，未取得完整的重叠样本。"
    }

    private func checkStability(_ service: NetworkService) async {
        stability = NetworkStability()
        progress[.wifi] = "正在检测…"
        for index in 0..<20 {
            if index > 0 { try? await Task.sleep(for: .seconds(1)) }
            guard !Task.isCancelled else { return }
            if wifiAvailable {
                let probe = try? await service.ping()
                guard !Task.isCancelled else { return }
                if let probe { stability.successes.append(probe) }
                else { stability.failures += 1 }
            } else {
                stability.skipped += 1
            }
            progress[.wifi] = "已检测 \(stability.checked) / 20"
        }
    }
}
