import Foundation
import ZIPFoundation

enum ArchiveEngine {
    static let rejected = DocumentIssue(
        "压缩包损坏，或包含不安全路径、链接、空文件或超限内容。", "Invalid archive, unsafe entry, empty file or extraction limit exceeded.")

    // Split PDFs can have identical page names in different staging directories.
    private static func entryName(_ source: URL, nextSuffix: inout [String: Int]) throws -> String {
        let name = try DocumentDisk.safe(source.lastPathComponent)
        let key = name.lowercased()
        guard var number = nextSuffix[key] else {
            nextSuffix[key] = 2
            return name
        }
        let ext = (name as NSString).pathExtension
        var stem = (name as NSString).deletingPathExtension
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
        guard !urls.isEmpty else { throw rejected }
        progress.totalUnitCount = Int64(urls.count)
        if !extract {
            let url = folder.appending(path: "Archive.zip")
            do {
                let archive = try Archive(url: url, accessMode: .create)
                var nextSuffix = [String: Int]()
                for source in urls {
                    try PDFProcessor.check(progress)
                    _ = try source.bytes()
                    let name = try entryName(source, nextSuffix: &nextSuffix)
                    try archive.addEntry(with: name, fileURL: source, compressionMethod: .deflate)
                    progress.completedUnitCount += 1
                }
            }
            guard try Array(Archive(url: url, accessMode: .read)).count == urls.count else { throw DocumentIssue.write }
            return [url]
        }
        var output = [URL]()
        var remaining = 512 * 1024 * 1024
        var entries = 0
        for url in urls {
            let archive = try Archive(url: url, accessMode: .read)
            let start = output.count
            for entry in archive {
                try PDFProcessor.check(progress)
                entries += 1
                guard entries <= 1000 else { throw rejected }
                if entry.type == .directory { continue }
                let parts = entry.path.components(separatedBy: "/")
                guard entry.type == .file,
                    !parts.contains(where: { $0 == ".." || $0 == "." || $0.isEmpty || $0.contains("\\") }),
                    entry.uncompressedSize > 0, entry.uncompressedSize <= UInt64(remaining),
                    let component = parts.last
                else { throw rejected }
                // Only the leaf enters this new directory. Never follow archive paths.
                let leaf = URL(fileURLWithPath: try DocumentDisk.safe(component))
                let target = try DocumentDisk.available(folder, leaf.stem, leaf.pathExtension)
                guard DocumentDisk.fm.createFile(atPath: target.path, contents: nil) else { throw DocumentIssue.write }
                let writer = try FileHandle(forWritingTo: target)
                defer { try? writer.close() }
                var count = 0
                let crc = try archive.extract(entry) { bytes in
                    try PDFProcessor.check(progress)
                    guard bytes.count <= remaining else { throw rejected }
                    remaining -= bytes.count
                    count += bytes.count
                    try writer.write(contentsOf: bytes)
                }
                guard crc == entry.checksum, UInt64(count) == entry.uncompressedSize else { throw rejected }
                output.append(target)
            }
            guard output.count > start else { throw rejected }
            progress.completedUnitCount += 1
        }
        return output
    }
}
