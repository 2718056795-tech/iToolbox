import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// A file provider can unlink its temporary copy once its callback returns.
/// Keep the handle and any granted scope valid until the transfer completes.
final class OpenedImport {
    private enum Probe { case pdf, docx, anonymousNote }

    private(set) var name: String
    private let fileExtension: String
    private let probe: Probe?
    private let handle: FileHandle
    private let version: Version
    private let access: FileAccess

    // A handle pins the inode, not its contents. Ignore ctime and link count:
    // unlinking or renaming a provider copy is legitimate after the callback.
    struct Version: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let length: Int64
        let seconds: time_t
        let nanoseconds: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            length = Int64(info.st_size)
            #if canImport(Darwin)
            let modified = info.st_mtimespec
            #else
            let modified = info.st_mtim
            #endif
            seconds = modified.tv_sec
            nanoseconds = modified.tv_nsec
        }

        fileprivate static func metadata(at url: URL) throws -> stat {
            var info = stat()
            guard url.isFileURL, url.withUnsafeFileSystemRepresentation({ path in
                guard let path else { return false }
                return lstat(path, &info) == 0
            }) else { throw ImportFailure.unavailable }
            guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw ImportFailure.directory }
            return info
        }

        init(at url: URL) throws {
            self.init(try Self.metadata(at: url))
        }

        func check(_ info: stat) throws {
            guard self == Version(info) else { throw Self.changed }
        }

        fileprivate static var changed: ImportFailure { .message("选取后文件已更改，请重新选择。") }
    }

    /// Snapshot only file metadata in the picker callback. Opening a
    /// provider file or asking for URL resource values here can trigger a fetch.
    enum Selection: Sendable {
        case resident(Version)
        case placeholder
        case unavailable
        case invalid

        var isPlaceholder: Bool {
            if case .placeholder = self { return true }
            return false
        }

        init(at url: URL) {
            do {
                self = Self(metadata: try Version.metadata(at: url))
            } catch ImportFailure.directory {
                self = .invalid
            } catch {
                self = .unavailable
            }
        }

        init(metadata info: stat) {
            #if canImport(Darwin)
            // File Provider can report the final size on a dataless inode.
            // Downloading it may replace that inode or change its timestamps.
            if info.st_flags & UInt32(SF_DATALESS) != 0 {
                self = .placeholder
                return
            }
            #endif
            self = .resident(Version(info))
        }

        // Older iCloud placeholders can report zero bytes. Only ask on
        // the worker, and never exempt a downloaded iCloud file.
        func checkingPlaceholder(at url: URL) -> Self {
            #if canImport(Darwin)
            if case .resident(let version) = self, version.length == 0,
               let values = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
               values.ubiquitousItemDownloadingStatus == .notDownloaded {
                return .placeholder
            }
            #endif
            return self
        }

        // Run before coordination. Some providers make the URL accessible
        // only inside the accessor. Don't adopt a new occupant in the meantime.
        func prepared(at url: URL) throws -> Self {
            switch self {
            case .invalid: throw ImportFailure.directory
            case .unavailable:
                let current = Selection(at: url)
                if case .resident = current { throw Version.changed }
                return current
            case .placeholder:
                // A download may already have finished while earlier items
                // were copied. Pin its version before waiting for the lock.
                let current = Selection(at: url).checkingPlaceholder(at: url)
                if case .unavailable = current { return self }
                return current
            case .resident:
                return checkingPlaceholder(at: url)
            }
        }

        func open(_ url: URL, coordinated local: URL? = nil, format: ImportFormat,
                  access: FileAccess) throws -> OpenedImport {
            let source = local ?? url
            switch self {
            case .invalid: throw ImportFailure.directory
            case .unavailable where local == nil: throw ImportFailure.unavailable
            case .resident(let expected):
                // A coordinator may vend a separate snapshot. Only trust it
                // if it is the original inode or the selected file still matches.
                if source.path != url.path {
                    let input = try OpenedImport(source, format: format, suggestedName: url.lastPathComponent,
                                                 access: access)
                    if input.version != expected {
                        guard input.version.length == expected.length else { throw Version.changed }
                        try expected.check(Version.metadata(at: url))
                    }
                    return input
                }
                return try OpenedImport(source, format: format, suggestedName: url.lastPathComponent,
                                        access: access, expected: expected)
            case .placeholder, .unavailable:
                return try OpenedImport(source, format: format, suggestedName: url.lastPathComponent,
                                        access: access)
            }
        }
    }

    init(_ url: URL, format: ImportFormat, suggestedName: String? = nil, access: FileAccess? = nil,
         expected: Version? = nil, generatedNoteSuffix: Bool = false) throws {
        guard url.isFileURL else { throw ImportFailure.unavailable }
        let supplied = suggestedName.map { URL(fileURLWithPath: $0, isDirectory: false) } ?? url
        let file = try format.importName(for: supplied)
        name = file.lastPathComponent
        fileExtension = format == .drive ? "" : file.pathExtension.lowercased()
        if format == .documents && fileExtension.isEmpty {
            probe = .anonymousNote
        } else if fileExtension == "pdf", generatedNoteSuffix || supplied.lastPathComponent != file.lastPathComponent {
            probe = .pdf
        } else if format == .documents && generatedNoteSuffix && fileExtension == "docx" {
            probe = .docx
        } else {
            probe = nil
        }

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
        try expected?.check(info)
        let bytes = Int64(info.st_size)
        guard bytes > 0 || (format == .drive && bytes == 0) else { throw ImportFailure.empty }
        try format.checkSize(bytes, for: file)
        self.handle = input
        self.version = Version(info)
    }

    private func read(upTo count: Int) throws -> Data {
        do { return try handle.read(upToCount: count) ?? Data() }
        catch { throw ImportFailure.unavailable }
    }

    // Probe only explicitly selected files on the worker. A ZIP signature
    // only selects a size budget. Its private copy still needs proof of DOCX.
    private func copyExtension() throws -> String {
        guard let probe else { return fileExtension }
        let count = Int(min(8, version.length))
        var header = Data()
        while header.count < count {
            let chunk = try read(upTo: count - header.count)
            guard !chunk.isEmpty else { throw ImportFailure.unavailable }
            header.append(chunk)
        }
        do { try handle.seek(toOffset: 0) }
        catch { throw ImportFailure.unavailable }
        if probe != .docx, header.count == 8, header.starts(with: "%PDF-".utf8), (49...50).contains(header[5]),
           header[6] == 46, (48...57).contains(header[7]) { return "pdf" }
        if probe == .pdf {
            throw ImportFailure.message("临时文件缺少可识别的 PDF 文件头，请重新选择带有原扩展名的文档。")
        }
        if header.starts(with: [0x50, 0x4b, 0x03, 0x04]) { return "docx" }
        if probe == .docx {
            throw ImportFailure.message("粘贴内容与 DOCX 格式不符，请在「文件」中重新选择 Word 原件。")
        }
        throw ImportFailure.message("缺少原扩展名，无法确定文档类型。请在「文件」中确认并保留原扩展名（如 .txt），再重新选择或按文件夹筛选。")
    }

    /// One transfer per selection. Never reuse a supplied path for output.
    func copy(into directory: URL) throws -> URL {
        defer { try? handle.close() }
        try Task.checkCancellation()
        let ext = try copyExtension()
        let base = directory.appendingPathComponent(UUID().uuidString)
        let target = ext.isEmpty ? base : base.appendingPathExtension(ext)
        if probe == .anonymousNote { try ImportFormat.documents.checkSize(version.length, for: target) }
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
        var remaining = version.length
        while remaining > 0 {
            try Task.checkCancellation()
            let count = Int(min(remaining, 512 * 1024))
            let chunk = try read(upTo: count)
            guard !chunk.isEmpty else { throw ImportFailure.unavailable }
            do { try output.write(contentsOf: chunk) }
            catch { throw ImportFailure.writing }
            remaining -= Int64(chunk.count)
        }
        // A growing file is not an exact copy. Never announce it as complete.
        guard try read(upTo: 1).isEmpty else { throw Version.changed }
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0 else { throw ImportFailure.unavailable }
        try version.check(info)
        do { try output.close() } catch { throw ImportFailure.writing }
        try Task.checkCancellation()
        if probe != nil && ext == "docx" {
            #if ITB_DRIVE_TEST
            // The standalone Drive harness links no document parsers.
            throw ImportFailure.unavailable
            #else
            try NoteDocumentPackage.validate(target)
            try Task.checkCancellation()
            #endif
        }
        if probe == .anonymousNote { name += "." + ext }
        complete = true
        return target
    }
}
