import Foundation

/// One alert covers one ordered batch. Neither the ink nor the consent is persisted.
struct SignatureConsent {
    struct Batch: Equatable {
        var session: ObjectIdentifier
        var launch: UUID
        var step: UUID
        var files: [URL]
        var page: Int
        var ink: Data
        var x, y, scale: Double
    }

    struct Request: Identifiable {
        let id = UUID()
        fileprivate let batch: Batch
        fileprivate let versions: [LibraryStorage.Version]
        var count: Int { batch.files.count }
        var page: Int { batch.page }
    }

    private(set) var pending: Request?

    mutating func request(_ batch: Batch, versions: [LibraryStorage.Version]) -> Bool {
        pending = nil
        guard batch.files.count > 1, versions.count == batch.files.count,
              batch.page > 0, !batch.ink.isEmpty else { return false }
        pending = Request(batch: batch, versions: versions)
        return true
    }

    mutating func cancel() { pending = nil }

    mutating func confirm(_ request: Request, current: Batch?, versions: [LibraryStorage.Version]) -> Bool {
        guard pending?.id == request.id else { return false }
        pending = nil
        return request.batch == current && request.versions == versions
    }
}
