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
            return try extractBatch(urls, into: folder, progress: progress, preserveFolders: false).product.files
        }
        return try pack(urls, into: folder, progress: progress)
    }

    /// A workflow can retry compression after the source ZIP has gone away.
    /// Keep only checked members, including explicit directories, in archive
    /// order. Never discover files by recursively scanning a job directory.
    struct Tree {
        fileprivate let root: URL
        fileprivate let resolvedRoot: [String]
        fileprivate var items: [(url: URL, member: ArchiveDirectory.Member)] = []

        fileprivate func name(at index: Int) throws -> String {
            let (source, member) = items[index]
            let parts = source.pathComponents
            let base = root.pathComponents
            guard parts.starts(with: base) else { throw rejected }
            let relative = parts.dropFirst(base.count)
            let directory = member.size == 0
            let path = relative.joined(separator: "/") + (directory ? "/" : "")
            guard relative.count <= 32, path.utf8.count <= 1_024 else {
                throw DocumentIssue("合并后 ZIP 路径过长或超过 32 层，请缩短路径或分批处理。",
                                    "The combined ZIP path is too long or exceeds 32 levels. Shorten it or split the batch.")
            }
            _ = try components(path, directory: directory)
            // Check each implicit parent as well as the leaf. Resolving the
            // final path alone could hide a link to an equivalent spelling.
            var parent = root
            for part in relative.dropLast() {
                parent = parent.appending(component: part, directoryHint: .isDirectory)
                try checkDirectory(parent)
            }
            let attributes = try DocumentDisk.fm.attributesOfItem(atPath: source.path)
            let type = attributes[.type] as? FileAttributeType
            if directory {
                guard type == .typeDirectory else { throw rejected }
            } else {
                guard type == .typeRegular, (attributes[.size] as? NSNumber)?.intValue == member.size else {
                    throw rejected
                }
            }
            return path
        }
    }

    private static func checkDirectory(_ folder: URL) throws {
        guard folder.isFileURL,
              try DocumentDisk.fm.attributesOfItem(atPath: folder.path)[.type] as? FileAttributeType == .typeDirectory
        else { throw rejected }
    }

    static func pack(_ urls: [URL], into folder: URL, progress: Progress, tree: Tree? = nil) throws -> [URL] {
        guard !urls.isEmpty else { throw rejected }
        try PDFProcessor.check(progress)
        try checkDirectory(folder)
        if let tree {
            try checkDirectory(tree.root)
            guard tree.items.filter({ $0.member.size > 0 }).map(\.url) == urls,
                  tree.root.resolvingSymlinksInPath().pathComponents == tree.resolvedRoot,
                  !folder.resolvingSymlinksInPath().pathComponents.starts(with: tree.resolvedRoot) else { throw rejected }
        }
        let sources = tree?.items.map(\.url) ?? urls
        progress.totalUnitCount = Int64(sources.count)
        progress.completedUnitCount = 0
        let url = folder.appending(path: "Archive.zip")
        var created = false
        var complete = false
        var paths = [String]()
        defer { if created && !complete { DocumentDisk.clean(url) } }
        do {
            let archive = try Archive(url: url, accessMode: .create)
            created = true
            var nextSuffix = [String: Int]()
            for (index, source) in sources.enumerated() {
                try PDFProcessor.check(progress)
                let name: String
                if let tree {
                    name = try tree.name(at: index)
                    paths.append(name)
                } else {
                    _ = try source.bytes()
                    name = try entryName(source.lastPathComponent, nextSuffix: &nextSuffix)
                }
                try archive.addEntry(with: name, fileURL: source, compressionMethod: .deflate)
                try PDFProcessor.check(progress)
                progress.completedUnitCount += 1
            }
        }
        let entries = try Array(Archive(url: url, accessMode: .read))
        guard entries.count == sources.count else { throw DocumentIssue.write }
        if let tree {
            // Check the CRC computed during compression, including on retry
            // where a damaged file can still have the original byte count.
            var directory = ArchiveDirectory()
            let written = try directory.inspect(url) { try PDFProcessor.check(progress) }
            guard written.count == tree.items.count else { throw rejected }
            for (index, entry) in entries.enumerated() {
                let expected = tree.items[index].member
                guard entry.path(using: .utf8).utf8.elementsEqual(paths[index].utf8),
                      entry.type == (expected.size == 0 ? .directory : .file),
                      written[index].size == expected.size, written[index].checksum == expected.checksum
                else { throw rejected }
            }
        }
        try PDFProcessor.check(progress)
        complete = true
        return [url]
    }

    /// Files retain archive order for previews and workflows. The export
    /// folder contains only the extracted tree, never the source archives.
    static func unpack(_ urls: [URL], into folder: URL, progress: Progress,
                       password: String? = nil) throws -> DocumentProduct {
        try extractBatch(urls, into: folder, progress: progress, password: password).product
    }

    static func extractBatch(_ urls: [URL], into folder: URL, progress: Progress,
                             preserveFolders: Bool = true,
                             password: String? = nil) throws -> (product: DocumentProduct, tree: Tree) {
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
        let title = grouped ? fallback : ((try? DocumentDisk.safe(UniversalArchive.archiveStem(for: urls[0]))) ?? fallback)
        let root = try stage.child(title)
        var tree = Tree(root: root.url, resolvedRoot: root.url.resolvingSymlinksInPath().pathComponents)
        var explicitDirectories = Set<URL>()
        var names = [String: Int]()
        var directory = ArchiveDirectory()
        var output = [URL]()
        var hasTree = grouped
        do {
            for url in urls {
                try PDFProcessor.check(progress)
                guard url.isFileURL else { throw rejected }
                _ = try url.bytes()
                let format = try UniversalArchive.detect(url)
                let target: Folder
                if grouped {
                    let name = (try? DocumentDisk.safe(UniversalArchive.archiveStem(for: url))) ?? fallback
                    target = try root.child(entryName(name, directory: true, nextSuffix: &names))
                } else {
                    target = root
                }
                let start = output.count
                if format == .zip {
                    let members = try directory.inspect(url) { try PDFProcessor.check(progress) }
                    let archive = try Archive(url: url, accessMode: .read)
                    var seen = 0
                    for entry in archive {
                        try PDFProcessor.check(progress)
                        guard seen < members.count else { throw rejected }
                        let member = members[seen]
                        seen += 1
                        guard entry.type != .symlink, entry.checksum == member.checksum,
                              entry.uncompressedSize == UInt64(member.size),
                              entry.compressedSize == UInt64(member.compressed) else { throw rejected }
                        // Some writers store UTF-8 or Windows GBK/Shift-JIS without setting the language flag.
                        let decoded = UniversalArchive.decodeLegacyPath(
                            utf8: entry.path(using: .utf8),
                            fallback: { entry.path },
                            gb18030: { entry.path(using: UniversalArchive.gb18030Encoding) },
                            shiftJIS: { entry.path(using: .shiftJIS) }
                        )
                        var path = try components(decoded, directory: entry.type == .directory)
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
                            tree.items.append((file, member))
                        } else {
                            guard member.size == 0, member.checksum == 0 else { throw rejected }
                            if preserveFolders, explicitDirectories.insert(parent.url).inserted {
                                tree.items.append((parent.url, member))
                            }
                        }
                    }
                    guard seen == members.count, output.count > start else { throw rejected }
                } else {
                    let items = try UniversalArchive.readEntries(
                        from: url, format: format, password: password, progress: progress
                    ) { count, bytes in
                        try directory.reserve(entries: count, bytes: bytes)
                    }
                    for item in items {
                        try PDFProcessor.check(progress)
                        var path = try components(item.path, directory: item.isDirectory)
                        let leaf = item.isDirectory ? nil : path.removeLast()
                        var parent = target
                        if preserveFolders && !path.isEmpty {
                            hasTree = true
                            for part in path { parent = try parent.child(part) }
                        }
                        if let leaf {
                            let file = try parent.newFile(leaf)
                            if !item.data.isEmpty {
                                let writer = try FileHandle(forWritingTo: file)
                                defer { try? writer.close() }
                                try writer.write(contentsOf: item.data)
                                try writer.close()
                            }
                            output.append(file)
                            let member = ArchiveDirectory.Member(
                                size: item.data.count, compressed: item.data.count, checksum: item.checksum
                            )
                            tree.items.append((file, member))
                        } else if preserveFolders, explicitDirectories.insert(parent.url).inserted {
                            let member = ArchiveDirectory.Member(size: 0, compressed: 0, checksum: 0)
                            tree.items.append((parent.url, member))
                        }
                    }
                    guard output.count > start else { throw rejected }
                }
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
        return (product, tree)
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
        // A ZIP identifies a parent by its exact spelling. String equality
        // folds NFC and NFD, which is correct only when reserving disk names.
        private var directories = [Data: Folder]()
        private var directoryKeys = Set<String>()
        private var nextSuffix = [String: Int]()

        init(parent: URL, name: String) throws {
            url = parent.appending(component: name, directoryHint: .isDirectory)
            try DocumentDisk.fm.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        }

        func child(_ name: String) throws -> Folder {
            let spelling = Data(name.utf8)
            if let existing = directories[spelling] { return existing }
            let key = name.lowercased()
            guard nextSuffix[key] == nil || directoryKeys.contains(key) else { throw rejected }
            // Keep "Reports" and "reports" distinct even on a case-insensitive volume.
            let unique = try entryName(name, directory: true, nextSuffix: &nextSuffix)
            let folder = try Folder(parent: url, name: unique)
            directoryKeys.insert(unique.lowercased())
            directories[spelling] = folder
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
