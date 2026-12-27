import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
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
            // Only for an explicitly deferred, stable local file.
            let version = Result { try OpenedImport.Version(at: url) }
            open = { try OpenedImport(url, format: format, access: grant, expected: version.get()) }
        }
        return Self(name: url.lastPathComponent) { directory in
            let input = try open()
            return (try input.copy(into: directory), input.name)
        }
    }

    static func hasInboxComponent(_ url: URL) -> Bool {
        // Some hosts expose <bundle-id>-Inbox as a symlink outside the
        // guest's tmp. Match its lexical parent before the alias can move.
        url.standardizedFileURL.pathComponents.dropLast().contains {
            $0 == "Inbox" || ($0.hasSuffix("-Inbox") && $0 != "-Inbox")
        }
    }

    // Some hosts map HOME/Inbox to a per-app subdirectory of TMPDIR. Only
    // resolve aliases of our known roots, never the selected file itself.
    private static let transientRoots: Set<String> = {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        func aliases(_ roots: [URL]) -> Set<String> {
            Set(roots.flatMap { [$0.standardizedFileURL.path, $0.resolvingSymlinksInPath().path] }
                .filter { !$0.isEmpty && $0 != "/" })
        }
        var inboxes = [home.appendingPathComponent("Inbox", isDirectory: true)]
        #if canImport(Darwin)
        inboxes.append(URL.documentsDirectory.appendingPathComponent("Inbox", isDirectory: true))
        #endif
        return aliases(inboxes + [FileManager.default.temporaryDirectory, home.appendingPathComponent("tmp", isDirectory: true)])
    }()

    /// Count free slots, not just the process limit. Leave headroom for
    /// output writers, the picker and other work. F_GETFD reads no file data.
    static func captureCapacity(upTo count: Int) -> Int {
        let reserve = 8
        let maximum = min(count, 500)
        guard maximum > 0 else { return 0 }
        let limit = sysconf(Int32(_SC_OPEN_MAX))
        guard limit > reserve else { return 0 }
        var free = 0
        for fd in 0..<min(limit, Int(Int32.max)) {
            if fcntl(Int32(fd), F_GETFD) == -1 && errno == EBADF {
                free += 1
                if free >= maximum + reserve { return maximum }
            }
        }
        return max(0, free - reserve)
    }

    static func documents(_ urls: [URL], format: ImportFormat, in folder: FilteredFolder? = nil) -> [Self] {
        let transient = urls.map(isTransientProviderCopy)
        let needed = transient.filter { $0 }.count
        let available = captureCapacity(upTo: needed)
        guard needed <= available else {
            // Keep the nonthrowing picker API and one result per selection.
            // Reject before opening any handles or copying a partial batch.
            let reason = ImportFailure.message(
                "本次选择含 \(needed) 个临时文件，当前最多可保留 \(available) 个。请减少数量或分批选择。")
            return urls.map { url in Self(name: url.lastPathComponent) { _ in throw reason } }
        }
        return zip(urls, transient).map { url, temporary in
            document(url, format: format, temporary: temporary, in: folder)
        }
    }

    static func document(_ url: URL, format: ImportFormat, in folder: FilteredFolder? = nil) -> Self {
        document(url, format: format, temporary: isTransientProviderCopy(url), in: folder)
    }

    private static func document(_ url: URL, format: ImportFormat, temporary: Bool, in folder: FilteredFolder?) -> Self {
        let grant = folder?.access ?? FileAccess(url: url)
        // Even a failed capture is final for a transient URL. Reopening it
        // later could return another selection with exactly the same name.
        if temporary { return .picked(url, format: format, access: grant) }
        return inPlace(url, access: grant, format: format)
    }

    static func selected(_ url: URL, in folder: FilteredFolder, format: ImportFormat) -> Self {
        document(url, format: format, in: folder)
    }

    /// LiveContainer and some hosts rewrite Inbox into a guest-specific path.
    /// Treat any Inbox segment as a short-lived copy, not only the sandbox root.
    private static func isTransientProviderCopy(_ url: URL) -> Bool {
        let parent = url.deletingLastPathComponent().standardizedFileURL.path
        if transientRoots.contains(where: { parent == $0 || parent.hasPrefix($0 + "/") }) { return true }
        return hasInboxComponent(url)
    }

    static func inPlace(_ url: URL, access: FileAccess, format: ImportFormat) -> Self {
        let snapshot = OpenedImport.Selection(at: url)
        return Self(name: url.lastPathComponent) { directory in
            // Retain the granted URL and keep the read coordinated through
            // the last byte. iCloud only needs to fetch the chosen documents.
            defer { withExtendedLifetime(access) {} }
            _ = try format.importName(for: url)
            let selection = try snapshot.prepared(at: url)
            func copy(coordinated local: URL? = nil) throws -> Copy {
                try Task.checkCancellation()
                let input = try selection.open(url, coordinated: local, format: format, access: access)
                return (try input.copy(into: directory), input.name)
            }
            #if canImport(UniformTypeIdentifiers)
            let coordinator = NSFileCoordinator()
            let cancellation = ReadCancellation(coordinator)
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                var failure: NSError?
                var result: Result<Copy, Error>?
                coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { local in
                    result = Result { try copy(coordinated: local) }
                }
                // Never retry a failed version check against the path. Only
                // fall back when coordination did not invoke the accessor.
                if let result {
                    let output = try result.get()
                    do {
                        try Task.checkCancellation()
                        if let failure { throw failure }
                        return output
                    } catch {
                        try? FileManager.default.removeItem(at: output.url)
                        throw error
                    }
                }
                // Some hosts return a readable scoped URL that the coordinator
                // cannot lock. Keep the grant and copy the chosen file directly.
                return try copy()
            } onCancel: {
                cancellation.cancel()
            }
            #else
            return try copy()
            #endif
        }
    }

    #if canImport(UniformTypeIdentifiers)
    /// A provider can advertise a preview before the document. Prefer the
    /// exact type, then its subtypes (e.g. UTF-8 text for .txt), then aliases
    /// registered for the same suffix. An unrelated preview is not a copy.
    static func pasteRepresentation(_ types: [UTType], named file: URL?, format: ImportFormat) -> UTType? {
        guard let file, !file.pathExtension.isEmpty, format.accepts(file) else { return types.first }
        guard let requested = UTType(filenameExtension: file.pathExtension) else {
            return format == .drive ? types.first(where: { $0 == .data }) : nil
        }
        if let exact = types.first(where: { $0 == requested }) { return exact }
        if let subtype = types.first(where: { $0.conforms(to: requested) }) { return subtype }
        let aliases = UTType.types(tag: file.pathExtension, tagClass: .filenameExtension, conformingTo: nil)
            .filter { ![UTType.item, .data, .content, .text, .plainText].contains($0) }
        if let alias = types.first(where: { type in aliases.contains { type.conforms(to: $0) } }) { return alias }
        // An unregistered extension can still carry an opaque binary file.
        if format == .drive, requested.isDynamic { return types.first(where: { $0 == .data }) }
        return nil
    }

    static func pasted(_ provider: NSItemProvider, format: ImportFormat) -> Self {
        let supplied = provider.suggestedName.flatMap { name -> URL? in
            guard !name.isEmpty else { return nil }
            let file = URL(fileURLWithPath: name, isDirectory: false)
            if format != .drive, ["tmp", "temp"].contains(file.pathExtension.lowercased()),
               format.accepts(file.deletingPathExtension()) { return file.deletingPathExtension() }
            return file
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
        let allowed = format.contentTypes
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
            .filter { type in
                !type.conforms(to: .url) && allowed.contains { type.conforms(to: $0) }
            }
        guard let type = pasteRepresentation(types, named: supplied, format: format) else {
            return Self(name: name) { _ in
                if !types.isEmpty {
                    throw ImportFailure.message("粘贴内容与文件扩展名不符，请从「文件」选择原件。")
                }
                throw ImportFailure.message("没有可读取的\(format.label)副本，请改用「按文件夹筛选」。")
            }
        }
        let preferred = type.preferredFilenameExtension ?? (type.conforms(to: .plainText) ? "txt" : nil)
        let filename: String?
        if format == .drive {
            do {
                filename = try DriveFile.pastedName(supplied?.lastPathComponent,
                                                    preferredExtension: type == .data ? nil : preferred)
            } catch {
                return Self(name: name) { _ in throw error }
            }
        } else if let supplied, !supplied.pathExtension.isEmpty, format.accepts(supplied) {
            filename = supplied.lastPathComponent
        } else {
            filename = preferred.map { name + "." + $0 }
        }

        // iOS grants a drop's access only if loading starts synchronously
        // inside onDrop. Only request a document, never dereference pasted URLs.
        let (stream, continuation) = AsyncThrowingStream<OpenedImport, Error>.makeStream()
        let progress = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
            guard let url else {
                continuation.finish(throwing: ImportFailure.unavailable)
                return
            }
            do {
                let input = try OpenedImport(url, format: format, suggestedName: filename ?? url.lastPathComponent)
                continuation.yield(input)
                continuation.finish()
            } catch { continuation.finish(throwing: error) }
        }
        continuation.onTermination = { reason in
            if case .cancelled = reason { progress.cancel() }
        }
        return Self(name: filename ?? name) { directory in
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
