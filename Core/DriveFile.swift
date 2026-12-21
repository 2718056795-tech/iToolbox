import Foundation

/// A private copy per selection or upload. Names are never used as a lookup key.
final class DriveFile: Identifiable {
    let id = UUID()
    let url: URL
    let size: Int
    var name: String { url.lastPathComponent }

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
