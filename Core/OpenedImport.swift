import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// A file provider can unlink its temporary copy once its callback returns.
/// Keep the handle and any granted scope valid until the transfer completes.
final class OpenedImport {
    let name: String
    private let fileExtension: String
    private let handle: FileHandle
    private let length: Int64
    #if canImport(Darwin)
    private final class Access {
        private let scoped: URL?
        init(_ url: URL) {
            // Local picker copies usually need no additional scope.
            scoped = url.startAccessingSecurityScopedResource() ? url : nil
        }
        deinit { scoped?.stopAccessingSecurityScopedResource() }
    }
    private let access: Access
    #endif

    init(_ url: URL, format: ImportFormat, suggestedName: String? = nil) throws {
        guard url.isFileURL else { throw ImportFailure.unavailable }
        let file = suggestedName.map { URL(fileURLWithPath: $0, isDirectory: false) } ?? url
        try format.validate(file)
        name = file.lastPathComponent
        fileExtension = file.pathExtension.lowercased()

        #if canImport(Darwin)
        self.access = Access(url)
        #endif
        let fd = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        }
        guard fd >= 0 else { throw ImportFailure.unavailable }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw ImportFailure.unavailable }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw ImportFailure.directory }
        let bytes = Int64(info.st_size)
        guard bytes > 0 else { throw ImportFailure.empty }
        if let limit = format.megabyteLimit(for: file), bytes > Int64(limit) * 1_048_576 {
            throw ImportFailure.message("此类文件最多支持 \(limit) MB，请先拆分文件。")
        }
        self.handle = input
        self.length = bytes
    }

    /// One transfer per selection. Never reuse a supplied path for output.
    func copy(into directory: URL) throws -> URL {
        defer { try? handle.close() }
        try Task.checkCancellation()
        let target = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(fileExtension)
        var complete = false
        do { try Data().write(to: target, options: .withoutOverwriting) }
        catch { throw ImportFailure.writing }
        defer { if !complete { try? FileManager.default.removeItem(at: target) } }
        guard let output = try? FileHandle(forWritingTo: target) else { throw ImportFailure.writing }
        defer { try? output.close() }
        var remaining = length
        while remaining > 0 {
            try Task.checkCancellation()
            let count = Int(min(remaining, 512 * 1024))
            guard let chunk = try? handle.read(upToCount: count), !chunk.isEmpty else {
                throw ImportFailure.unavailable
            }
            do { try output.write(contentsOf: chunk) }
            catch { throw ImportFailure.writing }
            remaining -= Int64(chunk.count)
        }
        try Task.checkCancellation()
        complete = true
        return target
    }
}
