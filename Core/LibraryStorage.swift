import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

enum LibraryStorage {
    // Only in memory. A label edit atomically replaces .record and changes
    // directory times, but neither changes the identity of a saved copy.
    struct Identity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
        }
    }

    struct Version: Equatable, Sendable {
        let identity: Identity
        let size: off_t
        let modified, modifiedNanos, changed, changedNanos: Int

        init?(_ info: stat) {
            guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_nlink == 1 else { return nil }
            identity = Identity(info)
            size = info.st_size
            #if canImport(Darwin)
            let m = info.st_mtimespec, c = info.st_ctimespec
            #else
            let m = info.st_mtim, c = info.st_ctim
            #endif
            modified = Int(m.tv_sec)
            modifiedNanos = Int(m.tv_nsec)
            changed = Int(c.tv_sec)
            changedNanos = Int(c.tv_nsec)
        }
    }

    struct Copy: Equatable, Sendable {
        let directory: Identity
        let file: Version? // nil means the listed name was already missing.

        func matches(_ url: URL) throws -> Bool {
            guard try LibraryStorage.directory(at: url.deletingLastPathComponent()) == directory else { return false }
            // A link or directory also has no regular-file version. Only ENOENT
            // can match a name that was absent when the row was displayed.
            guard let file else { return try LibraryStorage.type(at: url) == nil }
            return try LibraryStorage.version(at: url) == file
        }
    }

    struct Folder: Equatable, Sendable {
        let identity: Identity
        var files: [String: Version]

        func copy(_ name: String) -> Copy { Copy(directory: identity, file: files[name]) }

        func sameCopies(as other: Folder) -> Bool {
            identity == other.identity && files.count == other.files.count &&
                files.allSatisfy { $0.key == ".record" || $0.value == other.files[$0.key] }
        }
    }

    // A protected file that cannot be inspected is not evidence of a missing file.
    private static func attributes(at url: URL) throws -> stat? {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        var info = stat()
        if lstat(url.path, &info) == 0 { return info }
        if errno == ENOENT { return nil }
        throw CocoaError(.fileReadUnknown)
    }

    static func type(at url: URL) throws -> FileAttributeType? {
        guard let info = try attributes(at: url) else { return nil }
        switch info.st_mode & mode_t(S_IFMT) {
        case mode_t(S_IFDIR): return .typeDirectory
        case mode_t(S_IFREG): return .typeRegular
        case mode_t(S_IFLNK): return .typeSymbolicLink
        default: return .typeUnknown
        }
    }

    static func directory(at url: URL) throws -> Identity? {
        guard let info = try attributes(at: url), info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR) else { return nil }
        return Identity(info)
    }

    static func version(at url: URL) throws -> Version? {
        try attributes(at: url).flatMap(Version.init)
    }

    // A batch is flat. Resolve the manifest spelling, and reject duplicate
    // Unicode spellings, unlisted children, directories and links of either kind.
    static func snapshot(_ names: [String], in folder: URL, allowMissing: Bool = false) throws -> Folder? {
        guard let identity = try directory(at: folder), names.allSatisfy(LibraryFile.validName) else { return nil }
        var expected = Set(names)
        guard expected.count == names.count else { return nil }
        expected.insert(".record")
        var files = [String: Version]()
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            try Task.checkCancellation()
            guard let listed = expected.remove(name),
                  let file = try version(at: folder.appendingPathComponent(listed, isDirectory: false))
            else { return nil }
            files[listed] = file
        }
        guard files[".record"] != nil, allowMissing || expected.isEmpty else { return nil }
        // A listing alone cannot prove absence on a case-insensitive volume.
        for name in expected {
            try Task.checkCancellation()
            guard try type(at: folder.appendingPathComponent(name, isDirectory: false)) == nil else { return nil }
        }
        guard try directory(at: folder) == identity else { return nil }
        return Folder(identity: identity, files: files)
    }

    static func matches(_ names: [String], in folder: URL, allowMissing: Bool = false) throws -> Bool {
        try snapshot(names, in: folder, allowMissing: allowMissing) != nil
    }

    // Pin the checked directory. Never recursively remove anything that may
    // have arrived after inspection, even when deleting the final copy.
    static func unlinkFile(_ url: URL, in directory: Identity, matching expected: Version) throws {
        let fd = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { _ = close(fd) }
        let name = url.lastPathComponent
        var info = stat()
        guard fstat(fd, &info) == 0, Identity(info) == directory,
              fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0, Version(info) == expected,
              unlinkat(fd, name, 0) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    static func removeEmpty(_ folder: URL, matching identity: Identity) throws {
        guard try directory(at: folder) == identity, rmdir(folder.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
