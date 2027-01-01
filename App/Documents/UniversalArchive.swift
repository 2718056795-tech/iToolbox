import Foundation
import SevenZip
import SWCompression
import Unrar

/// Multi-format offline archive reader backed by SevenZip (7-Zip LZMA SDK),
/// Unrar (RARLAB UnRAR for RAR4/RAR5 + encrypted RAR), and SWCompression
/// (TAR / BZ2 / XZ / LZMA / LZ4). GZ uses the system zlib stream API.
/// ZIP stays on ArchiveDirectory + ZIPFoundation.
enum UniversalArchive {
    enum Format: Equatable {
        case zip
        case sevenZip
        case rar
        case tar
        case gzip
        case bzip2
        case xz
        case lzma
        case lz4
    }

    // Consume entries synchronously, in archive order. Only the current file
    // needs to stay alive while the engine writes to its private stage.
    enum Contents {
        case directory
        case file(size: Int, write: (ArchiveOutput) throws -> Void)
        case staged(URL, ArchiveDirectory.Member)

        var isDirectory: Bool {
            if case .directory = self { return true }
            return false
        }

        static func bytes(_ data: Data) -> Self {
            .file(size: data.count) { try $0.append(data) }
        }
    }

    typealias Consumer = (String, Contents) throws -> Void

    static let supportedExtensions: [String] = [
        "zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "tbz2", "xz", "txz", "lzma", "lz4"
    ]

    /// Only RAR accepts a password. Keep the field available if a file can't be identified.
    nonisolated static func shouldShowPassword(for urls: [URL]) async -> Bool {
        for url in urls {
            guard !Task.isCancelled, url.isFileURL,
                  let head = try? readHeader(url, limit: 512) else { return true }
            if let format = headerFormat(head) {
                if format == .rar { return true }
                continue
            }
            // Keep the existing short signature for password visibility
            // only. Extraction requires a full, checksummed header.
            if head.count >= 263, head.dropFirst(257).starts(with: "ustar".utf8) { continue }
            // Legacy TAR and LZMA can lack magic bytes. Require at least a full header.
            switch url.pathExtension.lowercased() {
            case "tar" where head.count >= 512: continue
            case "lzma" where head.count >= 13: continue
            default: return true
            }
        }
        return false
    }

    private static func headerFormat(_ head: Data) -> Format? {
        if head.count >= 6, head.starts(with: [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) { return .sevenZip }
        if head.count >= 6, head.starts(with: [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07]) { return .rar }
        if head.count >= 4, head.starts(with: [0x50, 0x4B, 0x03, 0x04])
            || head.starts(with: [0x50, 0x4B, 0x05, 0x06])
            || head.starts(with: [0x50, 0x4B, 0x07, 0x08]) { return .zip }
        if head.count >= 2, head.starts(with: [0x1F, 0x8B]) { return .gzip }
        if head.count >= 3, head.starts(with: [0x42, 0x5A, 0x68]) { return .bzip2 }
        if head.count >= 6, head.starts(with: [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) { return .xz }
        if head.count >= 4, head.starts(with: [0x04, 0x22, 0x4D, 0x18]) { return .lz4 }
        if ArchiveTarHeader.matches(head) { return .tar }
        return nil
    }

    static func detect(_ url: URL) throws -> Format {
        let head = try readHeader(url, limit: 512)
        if let format = headerFormat(head) { return format }
        switch url.pathExtension.lowercased() {
        case "7z": return .sevenZip
        case "rar": return .rar
        case "tar": return .tar
        case "gz", "tgz": return .gzip
        case "bz2", "tbz2": return .bzip2
        case "xz", "txz": return .xz
        case "lzma": return .lzma
        case "lz4": return .lz4
        default: return .zip
        }
    }

    static func archiveStem(for url: URL) -> String {
        let name = url.lastPathComponent
        let lower = name.lowercased()
        for compound in [".tar.gz", ".tar.bz2", ".tar.xz", ".tar.lzma", ".tar.lz4"] {
            if lower.hasSuffix(compound), name.count > compound.count {
                return String(name.dropLast(compound.count))
            }
        }
        return url.stem
    }

    /// Decode legacy Windows ZIP entry paths that omit the UTF-8 language flag
    /// (commonly GBK / GB18030 on Chinese Windows or Shift-JIS on Japanese Windows).
    static func decodeLegacyPath(utf8: String, fallback: () -> String, gb18030: () -> String, shiftJIS: () -> String) -> String {
        if !utf8.isEmpty { return utf8 }
        let cn = gb18030()
        if !cn.isEmpty { return cn }
        let jp = shiftJIS()
        if !jp.isEmpty { return jp }
        return fallback()
    }

    static let gb18030Encoding = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
    )

    static func readEntries(
        from url: URL,
        format: Format,
        password: String?,
        progress: Progress,
        staging: URL,
        budget: inout ArchiveDirectory,
        consume: Consumer
    ) throws {
        try PDFProcessor.check(progress)
        switch format {
        case .zip:
            throw ArchiveEngine.rejected
        case .sevenZip:
            try extractSevenZip(url, progress: progress, budget: &budget, consume: consume)
        case .rar:
            let cleanPassword = password.flatMap { $0.isEmpty ? nil : $0 }
            try extractRar(url, password: cleanPassword, progress: progress, budget: &budget, consume: consume)
        case .tar:
            try extractTarFile(url, source: url, progress: progress, budget: &budget, consume: consume)
        case .gzip:
            try extractGzip(url, staging: staging, progress: progress, budget: &budget, consume: consume)
        case .bzip2:
            let raw = try readBoundedData(url, progress: progress)
            try extractSingleOrTar(BZip2.decompress(data: raw), source: url, staging: staging,
                                   isTarHint: isTarCompound(url, singleExts: ["tbz2"]),
                                   progress: progress, budget: &budget, consume: consume)
        case .xz:
            let raw = try readBoundedData(url, progress: progress)
            try extractSingleOrTar(XZArchive.unarchive(archive: raw), source: url, staging: staging,
                                   isTarHint: isTarCompound(url, singleExts: ["txz"]),
                                   progress: progress, budget: &budget, consume: consume)
        case .lzma:
            let raw = try readBoundedData(url, progress: progress)
            try extractSingleOrTar(LZMA.decompress(data: raw), source: url, staging: staging,
                                   isTarHint: isTarCompound(url, singleExts: []),
                                   progress: progress, budget: &budget, consume: consume)
        case .lz4:
            let raw = try readBoundedData(url, progress: progress)
            try extractSingleOrTar(LZ4.decompress(data: raw), source: url, staging: staging,
                                   isTarHint: isTarCompound(url, singleExts: []),
                                   progress: progress, budget: &budget, consume: consume)
        }
    }

    // MARK: - 7-Zip (SevenZip.swift / 7-Zip LZMA C SDK)

    private static func extractSevenZip(
        _ url: URL, progress: Progress, budget: inout ArchiveDirectory, consume: Consumer
    ) throws {
        // In a mixed batch the password belongs to RAR, not to this 7Z.
        let issue = DocumentIssue("无法解压 7Z，请确认文件完整。暂不支持加密或分卷 7Z。",
                                  "Cannot extract 7Z. Check the file is complete. Encrypted or split 7Z is unsupported.")
        let archive: SevenZip.Archive
        do {
            archive = try SevenZip.Archive(fileURL: url)
        } catch {
            throw issue
        }
        let entries = archive.entries
        guard !entries.isEmpty else { throw ArchiveEngine.rejected }
        guard entries.count <= ArchiveDirectory.entryLimit else { throw ArchiveDirectory.Failure.limit }
        var totalBytes = 0
        for item in entries where !item.directory {
            try PDFProcessor.check(progress)
            try countFile(item.uncompressedSize, path: item.path, in: url, total: &totalBytes)
        }
        try budget.reserve(entries: entries.count, bytes: totalBytes)

        for item in entries {
            try PDFProcessor.check(progress)
            let path = normalizeForeignPath(item.path, isDirectory: item.directory)
            if item.directory {
                if !path.isEmpty { try consume(path, .directory) }
                continue
            }
            guard !path.isEmpty else { throw ArchiveEngine.rejected }
            try consume(path, .file(size: Int(item.uncompressedSize)) { output in
                let data: Data
                do {
                    data = try archive.extract(entry: item)
                } catch {
                    throw issue
                }
                try output.append(data)
            })
        }
    }

    private static func countFile(_ size: UInt64, path: String, in url: URL, total: inout Int) throws {
        guard size > 0 else { throw ArchiveEngine.emptyFile(path, in: url) }
        guard size <= UInt64(ArchiveDirectory.byteLimit - total) else { throw ArchiveDirectory.Failure.limit }
        total += Int(size)
    }

    // MARK: - RAR / RAR5 (Unrar.swift / RARLAB UnRAR)

    struct RarPaths {
        private var isDirectoryByName = [String: Bool]()

        mutating func record(_ name: String, directory: Bool) throws {
            // Unrar.swift 0.6.0 looks up the first Entry equal by fileName.
            // Numbering a second output cannot recover its actual contents.
            if let previousIsDirectory = isDirectoryByName[name], !previousIsDirectory || !directory {
                throw DocumentIssue("此 RAR 中有完整路径相同的文件，无法逐一读取。请分别命名后重新打包。",
                                    "This RAR contains duplicate file paths. Rename the files and repack the archive.")
            }
            isDirectoryByName[name] = directory
        }
    }

    private static func extractRar(
        _ url: URL, password: String?, progress: Progress, budget: inout ArchiveDirectory, consume: Consumer
    ) throws {
        let archive: Unrar.Archive
        do {
            archive = try Unrar.Archive(fileURL: url, password: password)
        } catch {
            throw DocumentIssue("无法打开此 RAR 压缩包，请确认文件完整且非分卷压缩。",
                                "Cannot open RAR archive. Check that it is complete and single-volume.")
        }
        if archive.isVolume {
            throw DocumentIssue("暂不支持分卷 RAR 压缩包，请先合并为单个压缩包。",
                                "Multi-volume RAR archives are not supported.")
        }
        if archive.isHeaderEncrypted && password == nil {
            throw DocumentIssue("此 RAR 压缩包已加密，请在上方输入解压密码后再试。",
                                "This RAR archive is encrypted. Enter the password above and try again.")
        }
        try PDFProcessor.check(progress)
        let entries = try readingRar(encrypted: archive.isHeaderEncrypted) { try archive.entries() }
        guard !entries.isEmpty else { throw ArchiveEngine.rejected }
        guard entries.count <= ArchiveDirectory.entryLimit else { throw ArchiveDirectory.Failure.limit }
        if entries.contains(where: \.encrypted) && password == nil {
            throw DocumentIssue("此 RAR 压缩包包含加密文件，请在上方输入解压密码后再试。",
                                "This RAR archive contains encrypted files. Enter the password above and try again.")
        }
        var totalBytes = 0
        var paths = RarPaths()
        for item in entries {
            try PDFProcessor.check(progress)
            try paths.record(item.fileName, directory: item.directory)
            if item.directory { continue }
            try countFile(item.uncompressedSize, path: item.fileName, in: url, total: &totalBytes)
        }
        try budget.reserve(entries: entries.count, bytes: totalBytes)

        for item in entries {
            try PDFProcessor.check(progress)
            let path = normalizeForeignPath(item.fileName, isDirectory: item.directory)
            if item.directory {
                if !path.isEmpty { try consume(path, .directory) }
                continue
            }
            guard !path.isEmpty else { throw ArchiveEngine.rejected }
            try consume(path, .file(size: Int(item.uncompressedSize)) { output in
                // Unrar's non-throwing callback reports cancellation as a
                // library error. Preserve the original write or cancel error.
                var failure: Error?
                do {
                    try readingRar(encrypted: item.encrypted || archive.isHeaderEncrypted) {
                        try archive.extract(item) { chunk, rarProgress in
                            guard failure == nil else { return }
                            do {
                                try output.append(chunk)
                            } catch {
                                failure = error
                                rarProgress.cancel()
                            }
                        }
                    }
                } catch {
                    throw failure ?? error
                }
                if let failure { throw failure }
            })
        }
    }

    private static func readingRar<T>(encrypted: Bool, _ read: () throws -> T) throws -> T {
        do {
            return try read()
        } catch UnrarError.missingPassword {
            throw DocumentIssue("此 RAR 压缩包已加密，请在上方输入解压密码后再试。",
                                "This RAR archive is encrypted. Enter the password above and try again.")
        } catch UnrarError.badPassword {
            throw DocumentIssue("解压密码不正确，请核对后重试。",
                                "Incorrect archive password.")
        } catch UnrarError.badData where encrypted {
            throw DocumentIssue("解压密码不正确或压缩包数据损坏。",
                                "Incorrect password or damaged RAR archive.")
        }
    }

    // MARK: - TAR & Single-Stream Compressed Formats

    private static func damagedTar(_ source: URL) -> DocumentIssue {
        let name = DocumentFilename.sourceLabel(source.lastPathComponent) ?? tr("当前压缩包", "Selected archive")
        return DocumentIssue("「\(name)」中的 TAR 数据不完整、已损坏或格式不受支持。",
                             "“\(name)” contains incomplete, damaged or unsupported TAR data.")
    }

    // Keep the temporary stream outside the export tree. A plain GZ can
    // move this exact file into place after all member trailers validate.
    private static func withSpool<T>(in staging: URL, write: (FileHandle) throws -> T,
                                     use: (URL, T) throws -> Void) throws {
        let file = staging.appending(component: UUID().uuidString, directoryHint: .notDirectory)
        try Data().write(to: file, options: [.withoutOverwriting, .completeFileProtection])
        defer { DocumentDisk.clean(file) }
        let handle = try FileHandle(forWritingTo: file)
        let result: T
        do {
            result = try write(handle)
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        try use(file, result)
    }

    private static func extractGzip(_ url: URL, staging: URL, progress: Progress,
                                    budget: inout ArchiveDirectory, consume: Consumer) throws {
        let size = try url.bytes()
        guard size >= 20 else { throw ArchiveEngine.rejected }
        guard size <= ArchiveDirectory.byteLimit else { throw ArchiveDirectory.Failure.limit }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        // ISIZE is only the final member's length modulo 2^32.
        try input.seek(toOffset: UInt64(size - 4))
        guard let tail = try input.read(upToCount: 4), tail.count == 4 else { throw ArchiveEngine.rejected }
        let lastSize = tail.reversed().reduce(0) { ($0 << 8) | Int($1) }
        guard lastSize <= ArchiveDirectory.byteLimit else { throw ArchiveDirectory.Failure.limit }
        try input.seek(toOffset: 0)
        try withSpool(in: staging) { writer in
            try ArchiveGzip.decode(size: size, tarHint: isTarCompound(url, singleExts: ["tgz"]),
                                   remainingBytes: budget.remainingBytes, check: { try PDFProcessor.check(progress) },
                                   read: { try input.read(upToCount: $0) ?? Data() },
                                   write: { try writer.write(contentsOf: $0) })
        } use: { file, result in
            guard try input.seekToEnd() == UInt64(size) else { throw ArchiveEngine.rejected }
            if result.isTar {
                guard result.size > 0 else { throw damagedTar(url) }
                guard (try? file.bytes()) == result.size else { throw DocumentIssue.write }
                try extractTarFile(file, source: url, progress: progress, budget: &budget, consume: consume)
            } else {
                let name = singleOutputName(source: url, hintedName: result.fileName)
                guard result.size > 0 else { throw ArchiveEngine.emptyFile(name, in: url) }
                try budget.reserve(entries: 1, bytes: result.size)
                let member = ArchiveDirectory.Member(size: result.size, compressed: size, checksum: result.checksum)
                try consume(name, .staged(file, member))
            }
        }
    }

    private static func extractSingleOrTar(
        _ payload: Data, source: URL, staging: URL, isTarHint: Bool,
        progress: Progress, budget: inout ArchiveDirectory, consume: Consumer
    ) throws {
        try PDFProcessor.check(progress)
        guard payload.count <= ArchiveDirectory.byteLimit else { throw ArchiveDirectory.Failure.limit }
        if isTarHint || ArchiveTarHeader.matches(payload) {
            guard !payload.isEmpty else { throw damagedTar(source) }
            // Read one entry at a time instead of copying all entry bodies
            // into TarContainer.open's array alongside the decoded payload.
            try withSpool(in: staging) { writer in
                var rest = payload
                while !rest.isEmpty {
                    try PDFProcessor.check(progress)
                    let chunk = rest.prefix(ArchiveOutput.chunkSize)
                    try writer.write(contentsOf: chunk)
                    rest = rest.dropFirst(chunk.count)
                }
            } use: { file, _ in
                guard (try? file.bytes()) == payload.count else { throw DocumentIssue.write }
                try extractTarFile(file, source: source, progress: progress, budget: &budget, consume: consume)
            }
            return
        }
        let name = singleOutputName(source: source, hintedName: nil)
        guard !payload.isEmpty else { throw ArchiveEngine.emptyFile(name, in: source) }
        try budget.reserve(entries: 1, bytes: payload.count)
        try consume(name, .bytes(payload))
    }

    private static func extractTarFile(
        _ url: URL, source: URL, progress: Progress, budget: inout ArchiveDirectory, consume: Consumer
    ) throws {
        let size = try url.bytes()
        guard size <= ArchiveDirectory.byteLimit else { throw ArchiveDirectory.Failure.limit }
        guard size >= ArchiveTarHeader.length, size.isMultiple(of: ArchiveTarHeader.length)
        else { throw damagedTar(source) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        do {
            try readTar(handle, size: size, source: source, progress: progress, budget: &budget, consume: consume)
        } catch is TarError {
            throw damagedTar(source)
        } catch ArchiveDirectory.Failure.invalid {
            throw damagedTar(source)
        }
    }

    private static func readTar(
        _ handle: FileHandle, size: Int, source: URL, progress: Progress,
        budget: inout ArchiveDirectory, consume: Consumer
    ) throws {
        var reader = TarReader(fileHandle: handle)
        // TarReader.process drains an autorelease pool per entry on iOS.
        while true {
            try PDFProcessor.check(progress)
            let start = try handle.offset()
            guard start <= UInt64(size) else { throw damagedTar(source) }
            try ArchiveTarHeader.checkNext(at: Int(start), length: size, budget: budget) { offset in
                try PDFProcessor.check(progress)
                try handle.seek(toOffset: UInt64(offset))
                return try handle.read(upToCount: ArchiveTarHeader.length) ?? Data()
            }
            try handle.seek(toOffset: start)
            let hasEntry = try reader.process { item -> Bool in
                guard let item else { return false }
                try PDFProcessor.check(progress)
                guard try handle.offset() <= UInt64(size) else { throw damagedTar(source) }
                try consumeTar(item, source: source, budget: &budget, consume: consume)
                return true
            }
            if !hasEntry { break }
        }
        // TarReader stops at the first pair of zero blocks. Only padding
        // may follow it, otherwise later members would disappear silently.
        while let tail = try handle.read(upToCount: ArchiveOutput.chunkSize), !tail.isEmpty {
            try PDFProcessor.check(progress)
            guard tail.allSatisfy({ $0 == 0 }) else { throw damagedTar(source) }
        }
        guard try handle.offset() == UInt64(size) else { throw damagedTar(source) }
    }

    private static func consumeTar(_ item: TarEntry, source: URL, budget: inout ArchiveDirectory, consume: Consumer) throws {
        switch item.info.type {
        case .directory:
            let path = normalizeTarPath(item.info.name, isDirectory: true)
            try budget.reserve(entries: 1, bytes: 0)
            if !path.isEmpty { try consume(path, .directory) }
        case .regular, .contiguous:
            let path = normalizeTarPath(item.info.name, isDirectory: false)
            guard !path.isEmpty, let data = item.data, item.info.size == data.count
            else { throw ArchiveEngine.rejected }
            guard !data.isEmpty else { throw ArchiveEngine.emptyFile(path, in: source) }
            try budget.reserve(entries: 1, bytes: data.count)
            try consume(path, .bytes(data))
        case .symbolicLink, .hardLink, .blockSpecial, .characterSpecial, .fifo, .socket, .unknown:
            throw ArchiveEngine.rejected
        }
    }

    // MARK: - Helpers

    private static func readHeader(_ url: URL, limit: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return (try handle.read(upToCount: limit)) ?? Data()
    }

    private static func readBoundedData(_ url: URL, progress: Progress) throws -> Data {
        let size = try url.bytes()
        guard size > 0 else { throw ArchiveEngine.rejected }
        guard size <= ArchiveDirectory.byteLimit else { throw ArchiveDirectory.Failure.limit }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        try PDFProcessor.check(progress)
        guard data.count == size else { throw ArchiveEngine.rejected }
        return data
    }

    private static func isTarCompound(_ url: URL, singleExts: [String]) -> Bool {
        url.pathExtension.lowercased() == "tar" || singleExts.contains(url.pathExtension.lowercased())
            || url.deletingPathExtension().pathExtension.lowercased() == "tar"
    }

    private static func singleOutputName(source: URL, hintedName: String?) -> String {
        if let hinted = hintedName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !hinted.isEmpty, !hinted.contains("/"), !hinted.contains("\\"),
           let safe = try? DocumentDisk.safe(hinted), safe == hinted {
            return safe
        }
        let stem = source.stem
        if !stem.isEmpty, let safe = try? DocumentDisk.safe(stem) {
            return safe
        }
        return "extracted.bin"
    }

    /// Normalize Windows backslashes for 7Z/RAR while still preserving all safety checks downstream.
    private static func normalizeForeignPath(_ raw: String, isDirectory: Bool) -> String {
        var path = raw.replacingOccurrences(of: "\\", with: "/")
        while path.hasPrefix("./") { path.removeFirst(2) }
        if path == "." || path == "./" { return "" }
        if isDirectory, !path.isEmpty, !path.hasSuffix("/") { path += "/" }
        return path
    }

    private static func normalizeTarPath(_ raw: String, isDirectory: Bool) -> String {
        var path = raw
        while path.hasPrefix("./") { path.removeFirst(2) }
        if path == "." || path == "./" || path.isEmpty { return "" }
        if isDirectory, !path.hasSuffix("/") { path += "/" }
        return path
    }

    #if DEBUG
    static func makeTar(_ items: [(name: String, isDirectory: Bool, body: Data)]) -> Data {
        let entries = items.map { item -> TarEntry in
            let info = TarEntryInfo(name: item.name, type: item.isDirectory ? .directory : .regular)
            return TarEntry(info: info, data: item.isDirectory ? Data() : item.body)
        }
        return TarContainer.create(from: entries)
    }

    static func makeTarSymlink(name: String, target: String) -> Data {
        var info = TarEntryInfo(name: name, type: .symbolicLink)
        info.linkName = target
        return TarContainer.create(from: [TarEntry(info: info, data: Data())])
    }

    static func makeGzip(_ data: Data, fileName: String? = nil) throws -> Data {
        try GzipArchive.archive(data: data, fileName: fileName)
    }
    #endif
}
