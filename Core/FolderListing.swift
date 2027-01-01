import Foundation
#if canImport(Combine)
import Combine
#endif

/// One directory listing per presented sheet. A provider can block inside
/// Foundation even after cancellation. Never wait for it on the main actor
/// or let an obsolete result replace a newer list.
@MainActor
final class FolderListing {
    enum State: Equatable {
        case loading, delayed, ready([URL]), failed, timedOut
    }

    #if canImport(Combine)
    @Published
    #endif
    private(set) var state: State = .loading

    typealias Read = @Sendable (_ isCancelled: () -> Bool) throws -> [URL]
    private let read: Read
    private let warnAfter: Duration
    private let remaining: Duration
    private let queue = OperationQueue()
    private var work: BlockOperation?
    private var timer: Task<Void, Never>?

    convenience init(folder: FilteredFolder, format: ImportFormat) {
        self.init { cancelled in
            try folder.files(matching: format, isCancelled: cancelled)
        }
    }

    init(warnAfter: Duration = .seconds(6), remaining: Duration = .seconds(24), read: @escaping Read) {
        self.read = read
        self.warnAfter = warnAfter
        self.remaining = remaining
        // A retry can proceed while the first kernel call is still unwinding.
        // A blocked provider must not exhaust Swift's cooperative thread pool.
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        start()
    }

    deinit {
        timer?.cancel()
        work?.cancel()
    }

    func retry() {
        guard state != .loading else { return }
        cancel()
        start()
    }

    func cancel() {
        timer?.cancel()
        timer = nil
        work?.cancel()
        work = nil
    }

    private func start() {
        let operation = BlockOperation()
        work = operation
        state = .loading
        operation.addExecutionBlock { [weak self, weak operation, read] in
            guard let operation, !operation.isCancelled else { return }
            let files = try? read { operation.isCancelled }
            guard !operation.isCancelled else { return }
            Task { @MainActor [weak self] in
                guard let self, self.work === operation else { return }
                self.timer?.cancel()
                self.timer = nil
                self.work = nil
                self.state = files.map(State.ready) ?? .failed
            }
        }
        timer = Task { [weak self, warnAfter, remaining] in
            do {
                try await Task.sleep(for: warnAfter)
                guard self?.work === operation else { return }
                self?.state = .delayed
                try await Task.sleep(for: remaining)
                guard self?.work === operation else { return }
                operation.cancel()
                self?.work = nil
                self?.timer = nil
                self?.state = .timedOut
            } catch { /* The sheet closed, completed or started a new read. */ }
        }
        queue.addOperation(operation)
    }
}

#if canImport(Combine)
extension FolderListing: ObservableObject {}
#endif
