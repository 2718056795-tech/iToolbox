import Foundation

extension DriveFile {
    static func selected(_ source: URL) throws -> DriveFile {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var issue: NSError?
        var result: Result<DriveFile, Error> = .failure(DriveFileError.unreadable)
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &issue) { url in
            result = Result {
                let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
                      let size = attributes.fileSize else { throw DriveFileError.unsupported }
                let file = try DriveFile(name: source.lastPathComponent, size: size)
                let reader = try FileHandle(forReadingFrom: url)
                defer { try? reader.close() }
                let writer = try file.makeWriter()
                var copied = 0
                while let chunk = try reader.read(upToCount: 128 * 1024), !chunk.isEmpty {
                    try Task.checkCancellation()
                    copied += chunk.count
                    guard copied <= size else { throw DriveFileError.unreadable }
                    try writer.write(contentsOf: chunk)
                }
                try writer.close()
                guard copied == size else { throw DriveFileError.unreadable }
                return file
            }
        }
        if let issue { throw issue }
        return try result.get()
    }
}
