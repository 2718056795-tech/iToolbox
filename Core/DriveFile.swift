import Foundation

/// A private copy per selection or upload. Names are never used as a lookup key.
final class DriveFile: Identifiable {
    let id = UUID()
    let url: URL
    let size: Int
    var name: String { url.lastPathComponent }

    /// ImportItem owns the picker's access grant and coordinates the read.
    /// Move the private copy on the same volume. Do not reopen the original.
    static func selected(_ item: ImportItem) async throws -> DriveFile {
        guard DriveRequest.validName(item.name) else { throw DriveFileError.unsupported }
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
        guard DriveRequest.validName(name), (0...DriveRequest.fileLimit).contains(size) else {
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
    case unsupported, unreadable, limit

    var errorDescription: String? {
        switch self {
        case .unsupported: return "请选择 64 MiB 以内的普通文件，文件名不能隐藏或含特殊路径字符。"
        case .unreadable: return "无法读取所选文件，请先下载到本机再试。"
        case .limit: return "每个方向最多 32 个文件，合计不超过 256 MiB。"
        }
    }
}
