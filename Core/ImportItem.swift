import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers

/// Foundation guarantees that cancel() may be called from any thread.
/// Keep the coordination and file access on their original task.
private struct ReadCancellation: @unchecked Sendable {
    private let coordinator: NSFileCoordinator
    init(_ coordinator: NSFileCoordinator) { self.coordinator = coordinator }
    func cancel() { coordinator.cancel() }
}
#endif

/// A file explicitly chosen in Files, the filtered folder list, or a system
/// paste/drop action. The caller only receives the private working copy.
struct ImportItem {
    typealias Copy = (url: URL, name: String)
    let name: String
    private let transfer: (URL) async throws -> Copy

    static func picked(_ url: URL, format: ImportFormat, captureNow: Bool = true, access: FileAccess? = nil) -> Self {
        let grant = access ?? FileAccess(url: url)
        let open: () throws -> OpenedImport
        if captureNow {
            let captured = Result { try OpenedImport(url, format: format, access: grant) }
            open = { try captured.get() }
        } else {
            // Past the handle budget, don't silently read a replacement.
            let version = Result { try OpenedImport.Version(at: url) }
            open = { try OpenedImport(url, format: format, access: grant, expected: version.get()) }
        }
        return Self(name: url.lastPathComponent) { directory in
            let input = try open()
            return (try input.copy(into: directory), input.name)
        }
    }

    // The container may return its own short-lived Inbox rather than the
    // guest application's copy. Capture the open file, not just its URL, while
    // the callback is still running. No bytes are read on the UI thread.
    static func capturedDriveCopy(_ url: URL, access: FileAccess) -> Self? {
        guard let handle = try? OpenedImport(url, format: .drive, access: access) else { return nil }
        return Self(name: handle.name) { directory in
            (try handle.copy(into: directory), handle.name)
        }
    }

    static func hasInboxComponent(_ url: URL) -> Bool {
        url.standardizedFileURL.pathComponents.contains { $0 == "Inbox" || $0 == "LiveContainer-Inbox" }
    }

    #if canImport(UniformTypeIdentifiers)
    // Some hosts map HOME/Inbox to a per-app subdirectory of TMPDIR. Only
    // resolve aliases of our known roots, never the selected file itself.
    private static let transientRoots: Set<String> = {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        func aliases(_ roots: [URL]) -> Set<String> {
            Set(roots.flatMap { [$0.standardizedFileURL.path, $0.resolvingSymlinksInPath().path] }
                .filter { !$0.isEmpty && $0 != "/" })
        }
        let inboxes = [URL.documentsDirectory, home].map { $0.appendingPathComponent("Inbox", isDirectory: true) }
        return aliases(inboxes + [FileManager.default.temporaryDirectory, home.appendingPathComponent("tmp", isDirectory: true)])
    }()

    static func documents(_ urls: [URL], format: ImportFormat, in folder: FilteredFolder? = nil) -> [Self] {
        // Never lose the first file's immediate handle just because the user
        // selected another one. Keep bounded descriptors plus *all* grants.
        urls.enumerated().map { index, url in
            document(url, format: format, captureCopyNow: index < 64, in: folder)
        }
    }

    static func document(_ url: URL, format: ImportFormat, captureCopyNow: Bool = true,
                         in folder: FilteredFolder? = nil) -> Self {
        // Some containers force copy mode for every document picker. Avoid
        // coordinating the container's own transient Inbox or tmp files.
        if folder == nil, format == .drive, captureCopyNow {
            let grant = FileAccess(url: url)
            if let file = capturedDriveCopy(url, access: grant) { return file }
            // A provider may still require a coordinated read to download
            // the original. Keep the grant across that asynchronous operation.
            return coordinated(url, access: grant, format: format)
        }
        let parent = url.deletingLastPathComponent().standardizedFileURL.path
        // Forced copies of folders can also be transient. Retain the parent
        // grant, and only capture the explicitly selected children.
        let grant = folder?.access ?? FileAccess(url: url)
        if isTransientProviderCopy(url, parent: parent) {
            return .picked(url, format: format, captureNow: captureCopyNow, access: grant)
        }
        return coordinated(url, access: grant, format: format)
    }

    static func selected(_ url: URL, in folder: FilteredFolder, format: ImportFormat) -> Self {
        document(url, format: format, in: folder)
    }

    /// LiveContainer and some hosts rewrite Inbox into a guest-specific path.
    /// Treat any Inbox segment as a short-lived copy, not only the sandbox root.
    private static func isTransientProviderCopy(_ url: URL, parent: String) -> Bool {
        if transientRoots.contains(where: { parent == $0 || parent.hasPrefix($0 + "/") }) { return true }
        return hasInboxComponent(url)
    }

    private static func coordinated(_ url: URL, access: FileAccess, format: ImportFormat) -> Self {
        Self(name: url.lastPathComponent) { directory in
            // Retain the granted URL and keep the read coordinated through
            // the last byte. iCloud only needs to fetch the chosen documents.
            defer { withExtendedLifetime(access) {} }
            _ = try format.importName(for: url)
            let coordinator = NSFileCoordinator()
            let cancellation = ReadCancellation(coordinator)
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                var failure: NSError?
                var result: Result<Copy, Error>?
                coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { local in
                    result = Result {
                        let input = try OpenedImport(local, format: format, suggestedName: url.lastPathComponent,
                                                     access: access)
                        return (try input.copy(into: directory), input.name)
                    }
                }
                try Task.checkCancellation()
                if failure == nil, let result {
                    return try result.get()
                }
                // Some hosts return a readable scoped URL that the coordinator
                // cannot lock. Keep the grant and copy the chosen file directly.
                let input = try OpenedImport(url, format: format, suggestedName: url.lastPathComponent, access: access)
                return (try input.copy(into: directory), input.name)
            } onCancel: {
                cancellation.cancel()
            }
        }
    }

    static func pasted(_ provider: NSItemProvider, format: ImportFormat) -> Self {
        let supplied = provider.suggestedName.flatMap { name -> URL? in
            guard !name.isEmpty else { return nil }
            return URL(fileURLWithPath: name, isDirectory: false)
        }
        let name = supplied?.lastPathComponent ?? format.label
        // Never retag a named lens file to make it fit a different selection.
        if (format == .zemax || format == .codeV), let supplied, !supplied.pathExtension.isEmpty,
           !format.accepts(supplied) {
            return Self(name: name) { _ in
                try format.validate(supplied)
                throw ImportFailure.unavailable
            }
        }
        let requested = supplied.flatMap { format.accepts($0) ? UTType(filenameExtension: $0.pathExtension) : nil }
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
            .filter { type in
                if format == .drive, type.conforms(to: .url) { return false }
                return format.contentTypes.contains { type.conforms(to: $0) }
            }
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
            if format == .drive, let supplied, format.accepts(supplied) {
                filename = supplied.lastPathComponent
            } else if let supplied, let requested, type.conforms(to: requested) {
                filename = supplied.lastPathComponent
            } else if format == .documents, type.conforms(to: .plainText), ext == nil {
                filename = name + ".txt"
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
