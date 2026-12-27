import Foundation
import ZIPFoundation

enum ArchiveEngine {
    static let rejected = DocumentIssue(
        "压缩包损坏、已加密，或包含不安全路径、链接或空文件。",
        "Damaged or encrypted ZIP, unsafe path, link or empty file.")

    // Split PDFs can have identical page names in different staging directories.
    private static func entryName(_ suggested: String, directory: Bool = false,
                                  nextSuffix: inout [String: Int]) throws -> String {
        let name = try DocumentDisk.safe(suggested)
        let key = name.lowercased()
        guard var number = nextSuffix[key] else {
            nextSuffix[key] = 2
            return name
        }
        let ext = directory ? "" : (name as NSString).pathExtension
        var stem = directory ? name : (name as NSString).deletingPathExtension
        while true {
            let suffix = " (\(number))" + (ext.isEmpty ? "" : "." + ext)
            // Leave room for the suffix within DocumentDisk.safe's UTF-8 limit.
            while !stem.isEmpty && stem.utf8.count + suffix.utf8.count >= 220 { stem.removeLast() }
            let candidate = try DocumentDisk.safe(stem + suffix)
            number += 1
            let candidateKey = candidate.lowercased()
            if nextSuffix[candidateKey] == nil {
                nextSuffix[key] = number
                nextSuffix[candidateKey] = 2
                return candidate
            }
        }
    }

    static func run(_ urls: [URL], into folder: URL, extract: Bool, progress: Progress) throws -> [URL] {
        if extract {
            return try unpack(urls, into: folder, progress: progress, preserveFolders: false).files
        }
        guard !urls.isEmpty else { throw rejected }
        try PDFProcessor.check(progress)
        progress.totalUnitCount = Int64(urls.count)
        progress.completedUnitCount = 0
        let url = folder.appending(path: "Archive.zip")
        var created = false
        var complete = false
        defer { if created && !complete { DocumentDisk.clean(url) } }
        do {
            let archive = try Archive(url: url, accessMode: .create)
            created = true
            var nextSuffix = [String: Int]()
            for source in urls {
                try PDFProcessor.check(progress)
                _ = try source.bytes()
                let name = try entryName(source.lastPathComponent, nextSuffix: &nextSuffix)
                try archive.addEntry(with: name, fileURL: source, compressionMethod: .deflate)
                try PDFProcessor.check(progress)
                progress.completedUnitCount += 1
            }
        }
        guard try Array(Archive(url: url, accessMode: .read)).count == urls.count else { throw DocumentIssue.write }
        try PDFProcessor.check(progress)
        complete = true
        return [url]
    }

    /// Files retain archive order for previews and workflows. The export
    /// folder contains only the extracted tree, never the source ZIPs.
    static func unpack(_ urls: [URL], into folder: URL, progress: Progress) throws -> DocumentProduct {
        try unpack(urls, into: folder, progress: progress, preserveFolders: true)
    }

    private static func unpack(_ urls: [URL], into folder: URL, progress: Progress,
                               preserveFolders: Bool) throws -> DocumentProduct {
        try PDFProcessor.check(progress)
        guard folder.isFileURL, !urls.isEmpty, urls.count <= ArchiveDirectory.entryLimit else { throw rejected }
        let info = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard info.isDirectory == true, info.isSymbolicLink != true else { throw rejected }
        progress.totalUnitCount = Int64(urls.count)
        progress.completedUnitCount = 0

        // Only delete a directory we created exclusively. A failure in the
        // last file or last archive must discard the entire batch.
        let stage = try Folder(parent: folder, name: UUID().uuidString)
        var complete = false
        defer { if !complete { DocumentDisk.clean(stage.url) } }
        _ = try DocumentDisk.directory(stage.url)
        let grouped = preserveFolders && urls.count > 1
        let fallback = tr("解压文件", "Extracted")
        let title = grouped ? fallback : ((try? DocumentDisk.safe(urls[0].stem)) ?? fallback)
        let root = try stage.child(title)
        var names = [String: Int]()
        var directory = ArchiveDirectory()
        var output = [URL]()
        var hasTree = grouped
        do {
            for url in urls {
                try PDFProcessor.check(progress)
                guard url.isFileURL else { throw rejected }
                _ = try url.bytes()
                let members = try directory.inspect(url) { try PDFProcessor.check(progress) }
                let target: Folder
                if grouped {
                    let name = (try? DocumentDisk.safe(url.stem)) ?? fallback
                    target = try root.child(entryName(name, directory: true, nextSuffix: &names))
                } else {
                    target = root
                }
                let archive = try Archive(url: url, accessMode: .read)
                let start = output.count
                var seen = 0
                for entry in archive {
                    try PDFProcessor.check(progress)
                    guard seen < members.count else { throw rejected }
                    let member = members[seen]
                    seen += 1
                    guard entry.type != .symlink, entry.checksum == member.checksum,
                          entry.uncompressedSize == UInt64(member.size),
                          entry.compressedSize == UInt64(member.compressed) else { throw rejected }
                    // Some writers store UTF-8 without setting the language flag.
                    // Leave non-UTF-8 legacy names to ZIPFoundation's decoder.
                    let utf8 = entry.path(using: .utf8)
                    var path = try components(utf8.isEmpty ? entry.path : utf8, directory: entry.type == .directory)
                    let leaf = entry.type == .file ? path.removeLast() : nil
                    var parent = target
                    if preserveFolders && !path.isEmpty {
                        hasTree = true
                        for part in path { parent = try parent.child(part) }
                    }
                    if let leaf {
                        guard member.size > 0, member.compressed > 0 else { throw rejected }
                        let file = try parent.newFile(leaf)
                        try write(entry, from: archive, to: file, size: member.size, progress: progress)
                        output.append(file)
                    } else {
                        guard member.size == 0, member.checksum == 0 else { throw rejected }
                    }
                }
                guard seen == members.count, output.count > start else { throw rejected }
                progress.completedUnitCount += 1
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch ArchiveDirectory.Failure.limit {
            throw DocumentIssue("单批解压最多 1,000 个条目，解压后合计不超过 512 MiB。",
                                "Extract up to 1,000 entries and 512 MiB of output per batch.")
        } catch let issue as DocumentIssue {
            try PDFProcessor.check(progress)
            throw issue
        } catch {
            try PDFProcessor.check(progress)
            if let error = error as? CocoaError, error.code == .fileWriteOutOfSpace {
                throw DocumentIssue.write
            }
            throw rejected
        }
        try PDFProcessor.check(progress)
        var product = DocumentProduct(files: output)
        product.archiveFolder = hasTree ? root.url : nil
        complete = true
        return product
    }

    private static func components(_ name: String, directory: Bool) throws -> [String] {
        var parts = name.components(separatedBy: "/")
        if directory, parts.last == "" { parts.removeLast() }
        guard !parts.isEmpty, parts.count <= 32 else { throw rejected }
        for part in parts {
            // Never normalize an unsafe name into a safe-looking relative path.
            guard (try? DocumentDisk.safe(part)) == part else { throw rejected }
        }
        return parts
    }

    private static func write(_ entry: Entry, from archive: Archive, to file: URL, size: Int,
                              progress: Progress) throws {
        let writer = try FileHandle(forWritingTo: file)
        defer { try? writer.close() }
        var remaining = size
        let crc = try archive.extract(entry, skipCRC32: false) { bytes in
            try PDFProcessor.check(progress)
            // Enforce the declared budget on the stream before each write,
            // including a DEFLATE stream that exceeds its advertised size.
            guard bytes.count <= remaining else { throw rejected }
            try writer.write(contentsOf: bytes)
            remaining -= bytes.count
        }
        try PDFProcessor.check(progress)
        guard remaining == 0, crc == entry.checksum else { throw rejected }
        try writer.close()
        guard try file.bytes() == size else { throw DocumentIssue.write }
    }

    /// Build parents component by component, only reusing directories created
    /// by this extraction. No path or file attributes from the ZIP are applied.
    private final class Folder {
        let url: URL
        private var directories = [String: Folder]()
        private var directoryKeys = Set<String>()
        private var nextSuffix = [String: Int]()

        init(parent: URL, name: String) throws {
            url = parent.appending(component: name, directoryHint: .isDirectory)
            try DocumentDisk.fm.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        }

        func child(_ name: String) throws -> Folder {
            if let existing = directories[name] { return existing }
            let key = name.lowercased()
            guard nextSuffix[key] == nil || directoryKeys.contains(key) else { throw rejected }
            // Keep "Reports" and "reports" distinct even on a case-insensitive volume.
            let unique = try entryName(name, directory: true, nextSuffix: &nextSuffix)
            let folder = try Folder(parent: url, name: unique)
            directoryKeys.insert(unique.lowercased())
            directories[name] = folder
            return folder
        }

        func newFile(_ name: String) throws -> URL {
            guard !directoryKeys.contains(name.lowercased()) else { throw rejected }
            let unique = try entryName(name, nextSuffix: &nextSuffix)
            let file = url.appending(component: unique, directoryHint: .notDirectory)
            try Data().write(to: file, options: [.withoutOverwriting, .completeFileProtection])
            return file
        }
    }
}
