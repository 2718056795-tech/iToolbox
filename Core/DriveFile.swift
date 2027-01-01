import Foundation

/// A private copy per selection or upload. Names are never used as a lookup key.
final class DriveFile: Identifiable {
    let id = UUID()
    let url: URL
    let size: Int
    var name: String { url.lastPathComponent }

    static func validateName(_ name: String) throws {
        guard DriveRequest.validName(name) else {
            let bytes = name.utf8.count
            if bytes > DriveRequest.nameByteLimit { throw DriveFileError.nameTooLong(bytes) }
            throw DriveFileError.unsupported
        }
    }

    /// A paste provider may supply just a stem or no name at all. Only use
    /// the selected representation's suffix, never the provider's tmp path.
    /// Direct file selections always keep their literal name.
    static func pastedName(_ suggested: String?, preferredExtension: String?) throws -> String {
        let name = suggested ?? ImportFormat.drive.label
        try validateName(name)
        guard (name as NSString).pathExtension.isEmpty,
              let ext = preferredExtension, !ext.isEmpty else { return name }
        let complete = name + "." + ext
        try validateName(complete)
        return complete
    }

    /// ImportItem owns the picker's access grant and coordinates the read.
    /// Move the private copy on the same volume. Do not reopen the original.
    static func selected(_ item: ImportItem) async throws -> DriveFile {
        try validateName(item.name)
        let folder = root
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = try await item.copy(into: folder)
        defer { try? FileManager.default.removeItem(at: copy.url) }
        try Task.checkCancellation()
        guard let size = try copy.url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            throw DriveFileError.unreadable
        }
        let file = try DriveFile(name: copy.name, size: size)
        try FileManager.default.moveItem(at: copy.url, to: file.url)
        return file
    }

    private static let root: URL = {
        #if os(iOS)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("iToolboxDrive", isDirectory: true)
        // Clear abandoned files from a previous interrupted process.
        try? FileManager.default.removeItem(at: folder)
        return folder
        #else
        return FileManager.default.temporaryDirectory
        #endif
    }()

    init(name: String, size: Int) throws {
        try Self.validateName(name)
        guard (0...DriveRequest.fileLimit).contains(size) else {
            throw DriveFileError.unsupported
        }
        self.size = size
        let folder = Self.root.appendingPathComponent(id.uuidString, isDirectory: true)
        url = folder.appendingPathComponent(name, isDirectory: false)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    func makeWriter() throws -> FileHandle {
        var options: Data.WritingOptions = [.withoutOverwriting]
        #if os(iOS)
        options.insert(.completeFileProtection)
        #endif
        try Data().write(to: url, options: options)
        return try FileHandle(forWritingTo: url)
    }
}

/// One PUT body. Only a fully written and closed private copy can enter the inbox.
final class DriveUpload {
    private let file: DriveFile
    private var writer: FileHandle?
    private var remaining: Int

    init(file: DriveFile) throws {
        self.file = file
        remaining = file.size
        writer = try file.makeWriter()
    }

    deinit { try? writer?.close() }

    func append(_ chunk: Data) throws -> DriveFile? {
        guard let writer, chunk.count <= remaining else { throw DriveRequest.Failure.invalid }
        if !chunk.isEmpty { try writer.write(contentsOf: chunk) }
        remaining -= chunk.count
        guard remaining == 0 else { return nil }
        try writer.close()
        self.writer = nil
        return file
    }
}

enum DriveFileError: LocalizedError {
    case unsupported, unreadable, limit, nameTooLong(Int)

    var errorDescription: String? {
        switch self {
        case .nameTooLong(let bytes):
            return "文件名含扩展名共 \(bytes) 个 UTF-8 字节，最多 \(DriveRequest.nameByteLimit) 字节。请缩短文件名并保留扩展名后重选。"
        case .unsupported: return "请选择 64 MiB 以内的普通文件，文件名不能隐藏或含特殊路径字符。"
        case .unreadable: return "无法读取所选文件，请先下载到本机再试。"
        case .limit: return "每个方向最多 32 个文件，合计不超过 256 MiB。"
        }
    }
}

/// Prepare one selection independently of the network session. Keep every
/// completed private copy even when a different provider item fails.
struct DriveImportBatch {
    private(set) var files = [DriveFile]()
    private(set) var failures = [String]()
    private(set) var cancelled = false

    static func prepare(_ items: [ImportItem], existing: [DriveFile],
                        progress: @escaping @MainActor (Int, String) -> Void) async -> Self {
        var result = Self()
        var bytes = existing.reduce(0) { $0 + $1.size }
        for (index, item) in items.enumerated() {
            if Task.isCancelled { result.cancelled = true; break }
            if existing.count + result.files.count >= DriveRequest.countLimit {
                result.failures.append("已达 32 个文件，余下 \(items.count - index) 个未加入。")
                break
            }
            await progress(index + 1, item.name)
            do {
                let file = try await DriveFile.selected(item)
                guard file.size <= DriveRequest.totalLimit - bytes else {
                    result.failures.append(item.describe(DriveFileError.limit))
                    continue
                }
                bytes += file.size
                result.files.append(file)
            } catch {
                if Task.isCancelled { result.cancelled = true; break }
                result.failures.append(item.describe(error))
            }
        }
        return result
    }

    var issue: String? {
        var lines = Array(failures.prefix(3))
        if failures.count > lines.count { lines.append("另有 \(failures.count - lines.count) 项未加入。") }
        if cancelled { lines.append("已取消，已完成的文件保留在列表中。") }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}
