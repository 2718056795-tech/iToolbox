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
    private let checkPDFHeader: Bool
    private let handle: FileHandle
    private let length: Int64
    private let access: FileAccess

    init(_ url: URL, format: ImportFormat, suggestedName: String? = nil, access: FileAccess? = nil) throws {
        guard url.isFileURL else { throw ImportFailure.unavailable }
        let supplied = suggestedName.map { URL(fileURLWithPath: $0, isDirectory: false) } ?? url
        let file = try format.importName(for: supplied)
        name = file.lastPathComponent
        fileExtension = format == .drive ? "" : file.pathExtension.lowercased()
        checkPDFHeader = fileExtension == "pdf" && supplied.lastPathComponent != file.lastPathComponent

        self.access = access ?? FileAccess(url: url)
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
        guard bytes > 0 || (format == .drive && bytes == 0) else { throw ImportFailure.empty }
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
        if checkPDFHeader {
            // Read the already-open handle on the worker, never reopen the
            // provider's path or consume the first bytes of the output.
            guard let header = try handle.read(upToCount: 8), header.count == 8,
                  header.starts(with: "%PDF-".utf8), (49...50).contains(header[5]),
                  header[6] == 46, (48...57).contains(header[7]) else {
                throw ImportFailure.message("临时文件缺少可识别的 PDF 文件头，请重新选择带有原扩展名的文档。")
            }
            try handle.seek(toOffset: 0)
        }
        let base = directory.appendingPathComponent(UUID().uuidString)
        let target = fileExtension.isEmpty ? base : base.appendingPathExtension(fileExtension)
        var complete = false
        var options: Data.WritingOptions = [.withoutOverwriting]
        #if os(iOS)
        options.insert(.completeFileProtection)
        #endif
        do { try Data().write(to: target, options: options) }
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
        // A growing file is not an exact copy. Never announce it as complete.
        guard try handle.read(upToCount: 1)?.isEmpty != false else { throw ImportFailure.unavailable }
        do { try output.close() } catch { throw ImportFailure.writing }
        try Task.checkCancellation()
        complete = true
        return target
    }
}
