import Foundation
import Combine

@MainActor
final class ChargeHistory: ObservableObject {
    @Published private var book = HistoryBook()
    @Published private(set) var storageWarning: String?
    private var storage: HistoryStorage?
    private let writer = DispatchQueue(label: "iToolbox.history", qos: .utility)
    private var lastCheckpoint: Date?
    private var saveOrder = HistorySaveOrder()
    private var pendingNote: Task<Void, Never>?

    init() {
        #if DEBUG && targetEnvironment(simulator)
        if DashboardSample.requested { return }
        #endif
        do {
            let directory = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true
            )
            let disk = HistoryStorage(file: directory.appendingPathComponent("ChargeHistory-v1.plist"))
            book = try HistoryBook(saved: disk.load())
            storage = disk
        } catch {
            // Never replace a previous archive we could not read.
            storageWarning = "本地历史无法读取，本次仅保留在内存中。请解锁设备后重新打开。"
        }
    }

    var hasCurrent: Bool { book.current != nil }
    var current: ChargeEntry? { book.current }
    var entries: [ChargeEntry] { book.archive }

    var note: String {
        get { current?.note ?? "" }
        set {
            guard let current else { return }
            book.annotate(id: current.id, note: newValue, cable: current.cable, load: current.load)
            pendingNote?.cancel()
            pendingNote = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(500)) }
                catch { return }
                self?.save()
            }
        }
    }

    func record(at time: Date, connected: Bool?, watts: Double?,
                temperature: Double?, identity: String?, adapterKey: String?) {
        let previousID = current?.id
        book.record(at: time, connected: connected, watts: watts,
                    temperature: temperature, identity: identity, adapterKey: adapterKey)
        if previousID != current?.id || (hasCurrent && time.timeIntervalSince(lastCheckpoint ?? .distantPast) >= 30) {
            save()
            lastCheckpoint = time
        }
    }

    func pause() {
        book.pause()
        save(immediately: true)
    }

    func annotate(_ id: UUID, note: String, cable: String, load: ChargeEntry.Load) -> Bool {
        guard current?.id == id || entries.contains(where: { $0.id == id }) else { return false }
        book.annotate(id: id, note: note, cable: cable, load: load)
        save()
        return true
    }

    func remove(_ indices: IndexSet) {
        let ids = Set(indices.compactMap { entries.indices.contains($0) ? entries[$0].id : nil })
        book.delete(ids: ids)
        save()
    }

    private func save(immediately: Bool = false) {
        pendingNote?.cancel()
        pendingNote = nil
        guard let storage else { return }
        let snapshot = book.snapshot
        let id = saveOrder.submit()
        if immediately {
            do {
                try writer.sync { try storage.save(snapshot) }
                publish(nil, for: id)
            } catch {
                publish("保存失败，请确认剩余空间。关闭应用后可能丢失本次记录。", for: id)
            }
        } else {
            writer.async { [weak self] in
                let failed: Bool
                do {
                    try storage.save(snapshot)
                    failed = false
                } catch {
                    failed = true
                }
                DispatchQueue.main.async { [weak self] in
                    self?.publish(failed ? "保存失败，请确认剩余空间。下次记录时会重试。" : nil, for: id)
                }
            }
        }
    }

    private func publish(_ message: String?, for id: UUID) {
        guard saveOrder.accept(id) else { return }
        storageWarning = message
    }
}
