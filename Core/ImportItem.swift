import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// A file explicitly chosen in Files, the filtered folder list, or a system
/// paste/drop action. The caller only receives the private working copy.
struct ImportItem {
    typealias Copy = (url: URL, name: String)
    let name: String
    private let transfer: (URL) async throws -> Copy

    static func picked(_ url: URL, format: ImportFormat, captureNow: Bool = true) -> Self {
        // Keep handles for transient host files. Large batches use the picker's
        // copy-on-import lifetime and open one at a time to avoid exhausting FDs.
        let captured = captureNow ? Result { try OpenedImport(url, format: format) } : nil
        return Self(name: url.lastPathComponent) { directory in
            let input = try captured?.get() ?? OpenedImport(url, format: format)
            return (try input.copy(into: directory), input.name)
        }
    }

    #if canImport(UniformTypeIdentifiers)
    static func selected(_ url: URL, in folder: FilteredFolder, format: ImportFormat) -> Self {
        Self(name: url.lastPathComponent) { directory in
            // Retain the scoped folder and keep the read coordinated through
            // the last byte. iCloud only needs to fetch the chosen documents.
            defer { withExtendedLifetime(folder) {} }
            try format.validate(url)
            let coordinator = NSFileCoordinator()
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                var failure: NSError?
                var result: Result<Copy, Error>?
                coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { local in
                    result = Result {
                        let input = try OpenedImport(local, format: format, suggestedName: url.lastPathComponent)
                        return (try input.copy(into: directory), input.name)
                    }
                }
                try Task.checkCancellation()
                guard failure == nil, let result else { throw ImportFailure.unavailable }
                return try result.get()
            } onCancel: {
                coordinator.cancel()
            }
        }
    }

    static func pasted(_ provider: NSItemProvider, format: ImportFormat) -> Self {
        let supplied = provider.suggestedName.flatMap { name -> URL? in
            guard !name.isEmpty else { return nil }
            return URL(fileURLWithPath: name, isDirectory: false)
        }
        let name = supplied?.lastPathComponent ?? format.label
        let requested = supplied.flatMap { format.accepts($0) ? UTType(filenameExtension: $0.pathExtension) : nil }
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
            .filter { type in format.contentTypes.contains { type.conforms(to: $0) } }
        guard let type = types.first(where: { $0 == requested }) ?? types.first else {
            return Self(name: name) { _ in
                throw ImportFailure.message("没有可读取的\(format.label)副本，请改用「按文件夹筛选」。")
            }
        }

        // iOS grants a drop's access only if loading starts synchronously
        // inside onDrop. Only request a document, never dereference pasted URLs.
        let (stream, continuation) = AsyncThrowingStream<OpenedImport, Error>.makeStream()
        let progress = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
            guard let url else {
                continuation.finish(throwing: ImportFailure.unavailable)
                return
            }
            let ext = format.accepts(url) ? url.pathExtension : type.preferredFilenameExtension
            let filename: String
            if let supplied, let requested, type.conforms(to: requested) {
                filename = supplied.lastPathComponent
            } else if let ext {
                filename = name + "." + ext
            } else {
                filename = url.lastPathComponent
            }
            do {
                let input = try OpenedImport(url, format: format, suggestedName: filename)
                continuation.yield(input)
                continuation.finish()
            } catch { continuation.finish(throwing: error) }
        }
        continuation.onTermination = { reason in
            if case .cancelled = reason { progress.cancel() }
        }
        return Self(name: name) { directory in
            var iterator = stream.makeAsyncIterator()
            guard let input = try await iterator.next() else { throw CancellationError() }
            return (try input.copy(into: directory), input.name)
        }
    }
    #endif

    func copy(into folder: URL) async throws -> Copy {
        try Task.checkCancellation()
        return try await transfer(folder)
    }

    func describe(_ error: Error) -> String {
        let short = name.split(whereSeparator: \.isNewline).joined(separator: " ")
        return "「\(short.prefix(64))」\(error.localizedDescription)"
    }
}
