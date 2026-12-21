import Foundation
import Combine

@MainActor
final class NetworkChecksModel: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var outcomes = [NetworkFamily: ExitOutcome]()
    @Published private(set) var history = NetworkExitHistory()
    @Published private(set) var storageWarning: String?
    private var task: Task<Void, Never>?
    private var generation = 0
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

    func start() {
        guard !running else { return }
        generation += 1
        let id = generation
        running = true
        outcomes = [:]
        task = Task { [weak self] in
            let service = NetworkService()
            defer { service.close() }
            await withTaskGroup(of: ExitOutcome.self) { group in
                for family in NetworkFamily.allCases {
                    group.addTask { await service.lookup(family) }
                }
                for await outcome in group {
                    guard let self, !Task.isCancelled, self.generation == id else { group.cancelAll(); break }
                    // Show either family as soon as it completes, even on an IPv4-only path.
                    self.outcomes[outcome.family] = outcome
                    if let result = outcome.result {
                        self.history.add(result)
                        self.save()
                    }
                }
            }
            guard let self, self.generation == id else { return }
            self.running = false
            self.task = nil
        }
    }

    func stop() {
        guard running else { return }
        generation += 1
        task?.cancel()
        task = nil
        running = false
    }

    func clearHistory() {
        do {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
            history = NetworkExitHistory()
            outcomes = [:]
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
}
