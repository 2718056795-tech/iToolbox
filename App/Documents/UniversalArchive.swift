import Foundation
import SevenZip
import SWCompression
import Unrar

/// Multi-format offline archive reader backed by SevenZip (7-Zip LZMA SDK),
/// Unrar (RARLAB UnRAR for RAR4/RAR5 + encrypted RAR), and SWCompression
/// (TAR / GZ / BZ2 / XZ / LZMA / LZ4). ZIP stays on ArchiveDirectory + ZIPFoundation.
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

    struct Entry {
        let path: String
        let isDirectory: Bool
        let data: Data
        let checksum: UInt32
    }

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
        if isTarData(head) { return .tar }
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
        reserve: (Int, Int) throws -> Void
    ) throws -> [Entry] {
        let cleanPassword = password.flatMap { $0.isEmpty ? nil : $0 }
        switch format {
        case .zip:
            throw ArchiveEngine.rejected
        case .sevenZip:
            return try extractSevenZip(url, password: cleanPassword, progress: progress, reserve: reserve)
        case .rar:
            return try extractRar(url, password: cleanPassword, progress: progress, reserve: reserve)
        case .tar:
            let raw = try readBoundedData(url)
            return try extractTar(raw, progress: progress, reserve: reserve)
        case .gzip:
            let raw = try readBoundedData(url)
            let headerName = (try? GzipHeader(archive: raw))?.fileName
            let payload = try GzipArchive.unarchive(archive: raw)
            return try extractSingleOrTar(payload, source: url, hintedName: headerName,
                                          isTarHint: isTarCompound(url, singleExts: ["tgz"]),
                                          progress: progress, reserve: reserve)
        case .bzip2:
            let raw = try readBoundedData(url)
            let payload = try BZip2.decompress(data: raw)
            return try extractSingleOrTar(payload, source: url, hintedName: nil,
                                          isTarHint: isTarCompound(url, singleExts: ["tbz2"]),
                                          progress: progress, reserve: reserve)
        case .xz:
            let raw = try readBoundedData(url)
            let payload = try XZArchive.unarchive(archive: raw)
            return try extractSingleOrTar(payload, source: url, hintedName: nil,
                                          isTarHint: isTarCompound(url, singleExts: ["txz"]),
                                          progress: progress, reserve: reserve)
        case .lzma:
            let raw = try readBoundedData(url)
            let payload = try LZMA.decompress(data: raw)
            return try extractSingleOrTar(payload, source: url, hintedName: nil,
                                          isTarHint: isTarCompound(url, singleExts: []),
                                          progress: progress, reserve: reserve)
        case .lz4:
            let raw = try readBoundedData(url)
            let payload = try LZ4.decompress(data: raw)
            return try extractSingleOrTar(payload, source: url, hintedName: nil,
                                          isTarHint: isTarCompound(url, singleExts: []),
                                          progress: progress, reserve: reserve)
        }
    }

    // MARK: - 7-Zip (SevenZip.swift / 7-Zip LZMA C SDK)

    private static func extractSevenZip(
        _ url: URL,
        password: String?,
        progress: Progress,
        reserve: (Int, Int) throws -> Void
    ) throws -> [Entry] {
        let archive: SevenZip.Archive
        do {
            archive = try SevenZip.Archive(fileURL: url)
        } catch {
            if password != nil {
                throw DocumentIssue("暂不支持解密带密码的 7Z 压缩包，请先取消密码或改用 RAR/ZIP。",
                                    "Encrypted 7Z archives are not supported yet.")
            }
            throw DocumentIssue("无法读取此 7Z 压缩包。文件可能已加密（7Z 暂不支持密码解密）或已损坏。",
                                "Cannot open 7Z archive. It may be encrypted or damaged.")
        }
        let entries = archive.entries
        guard !entries.isEmpty else { throw ArchiveEngine.rejected }
        var totalBytes = 0
        for item in entries where !item.directory {
            guard item.uncompressedSize <= UInt64(ArchiveDirectory.byteLimit),
                  let size = Int(exactly: item.uncompressedSize),
                  totalBytes <= ArchiveDirectory.byteLimit - size else {
                throw ArchiveDirectory.Failure.limit
            }
            totalBytes += size
        }
        try reserve(entries.count, totalBytes)

        var output = [Entry]()
        output.reserveCapacity(entries.count)
        for item in entries {
            try PDFProcessor.check(progress)
            let normalized = normalizeForeignPath(item.path, isDirectory: item.directory)
            guard !normalized.isEmpty else { continue }
            if item.directory {
                output.append(Entry(path: normalized, isDirectory: true, data: Data(), checksum: 0))
            } else {
                let data: Data
                do {
                    data = try archive.extract(entry: item)
                } catch {
                    throw DocumentIssue("7Z 解压失败。文件可能已加密（7Z 暂不支持密码解密）或已损坏。",
                                        "Failed to extract 7Z entry. The archive may be encrypted or damaged.")
                }
                guard UInt64(data.count) == item.uncompressedSize else { throw ArchiveEngine.rejected }
                output.append(Entry(path: normalized, isDirectory: false, data: data, checksum: crc32(data)))
            }
        }
        return output
    }

    // MARK: - RAR / RAR5 (Unrar.swift / RARLAB UnRAR)

    private static func extractRar(
        _ url: URL,
        password: String?,
        progress: Progress,
        reserve: (Int, Int) throws -> Void
    ) throws -> [Entry] {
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
        let entries: [Unrar.Entry]
        do {
            entries = try archive.entries()
        } catch UnrarError.missingPassword {
            throw DocumentIssue("此 RAR 压缩包已加密，请在上方输入解压密码后再试。",
                                "This RAR archive is encrypted. Enter the password above and try again.")
        } catch UnrarError.badPassword {
            throw DocumentIssue("解压密码不正确，请核对后重试。",
                                "Incorrect archive password.")
        } catch UnrarError.badData where password != nil || archive.isHeaderEncrypted {
            throw DocumentIssue("解压密码不正确或压缩包数据损坏。",
                                "Incorrect password or damaged RAR archive.")
        } catch {
            throw ArchiveEngine.rejected
        }
        guard !entries.isEmpty else { throw ArchiveEngine.rejected }
        if entries.contains(where: \.encrypted) && password == nil {
            throw DocumentIssue("此 RAR 压缩包包含加密文件，请在上方输入解压密码后再试。",
                                "This RAR archive contains encrypted files. Enter the password above and try again.")
        }
        var totalBytes = 0
        for item in entries where !item.directory {
            guard item.uncompressedSize <= UInt64(ArchiveDirectory.byteLimit),
                  let size = Int(exactly: item.uncompressedSize),
                  totalBytes <= ArchiveDirectory.byteLimit - size else {
                throw ArchiveDirectory.Failure.limit
            }
            totalBytes += size
        }
        try reserve(entries.count, totalBytes)

        var output = [Entry]()
        output.reserveCapacity(entries.count)
        for item in entries {
            try PDFProcessor.check(progress)
            let normalized = normalizeForeignPath(item.fileName, isDirectory: item.directory)
            guard !normalized.isEmpty else { continue }
            if item.directory {
                output.append(Entry(path: normalized, isDirectory: true, data: Data(), checksum: 0))
            } else {
                var data = Data()
                data.reserveCapacity(min(Int(item.uncompressedSize), 4 * 1024 * 1024))
                var overflow = false
                var cancelled = false
                do {
                    try archive.extract(item) { chunk, rarProgress in
                        if progress.isCancelled || Task.isCancelled {
                            cancelled = true
                            rarProgress.cancel()
                            return
                        }
                        if UInt64(data.count + chunk.count) > item.uncompressedSize {
                            overflow = true
                            rarProgress.cancel()
                            return
                        }
                        data.append(chunk)
                    }
                } catch UnrarError.missingPassword {
                    throw DocumentIssue("此 RAR 压缩包已加密，请在上方输入解压密码后再试。",
                                        "This RAR archive is encrypted. Enter the password above and try again.")
                } catch UnrarError.badPassword {
                    throw DocumentIssue("解压密码不正确，请核对后重试。",
                                        "Incorrect archive password.")
                } catch UnrarError.badData where item.encrypted || password != nil {
                    throw DocumentIssue("解压密码不正确或压缩包数据损坏。",
                                        "Incorrect password or damaged RAR archive.")
                }
                if cancelled { throw CancellationError() }
                try PDFProcessor.check(progress)
                guard !overflow, UInt64(data.count) == item.uncompressedSize else { throw ArchiveEngine.rejected }
                output.append(Entry(path: normalized, isDirectory: false, data: data, checksum: crc32(data)))
            }
        }
        return output
    }

    // MARK: - TAR & Single-Stream Compressed Formats (SWCompression)

    private static func extractSingleOrTar(
        _ payload: Data,
        source: URL,
        hintedName: String?,
        isTarHint: Bool,
        progress: Progress,
        reserve: (Int, Int) throws -> Void
    ) throws -> [Entry] {
        guard payload.count <= ArchiveDirectory.byteLimit else { throw ArchiveDirectory.Failure.limit }
        if isTarHint || isTarData(payload) {
            if let tarEntries = try? extractTar(payload, progress: progress, reserve: reserve), !tarEntries.isEmpty {
                return tarEntries
            }
            if isTarHint { throw ArchiveEngine.rejected }
        }
        let name = singleOutputName(source: source, hintedName: hintedName)
        try reserve(1, payload.count)
        return [Entry(path: name, isDirectory: false, data: payload, checksum: crc32(payload))]
    }

    private static func extractTar(
        _ data: Data,
        progress: Progress,
        reserve: (Int, Int) throws -> Void
    ) throws -> [Entry] {
        let tarEntries = try TarContainer.open(container: data)
        guard !tarEntries.isEmpty else { throw ArchiveEngine.rejected }

        var output = [Entry]()
        var totalBytes = 0
        for item in tarEntries {
            try PDFProcessor.check(progress)
            switch item.info.type {
            case .directory:
                let path = normalizeTarPath(item.info.name, isDirectory: true)
                if !path.isEmpty {
                    output.append(Entry(path: path, isDirectory: true, data: Data(), checksum: 0))
                }
            case .regular, .contiguous:
                let path = normalizeTarPath(item.info.name, isDirectory: false)
                guard !path.isEmpty else { throw ArchiveEngine.rejected }
                let bytes = item.data ?? Data()
                guard totalBytes <= ArchiveDirectory.byteLimit - bytes.count else {
                    throw ArchiveDirectory.Failure.limit
                }
                totalBytes += bytes.count
                output.append(Entry(path: path, isDirectory: false, data: bytes, checksum: crc32(bytes)))
            case .symbolicLink, .hardLink, .blockSpecial, .characterSpecial, .fifo, .socket, .unknown:
                throw ArchiveEngine.rejected
            }
        }
        guard !output.isEmpty else { throw ArchiveEngine.rejected }
        try reserve(output.count, totalBytes)
        return output
    }

    // MARK: - Helpers

    private static func readHeader(_ url: URL, limit: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return (try handle.read(upToCount: limit)) ?? Data()
    }

    private static func readBoundedData(_ url: URL) throws -> Data {
        let size = try url.bytes()
        guard size > 0 else { throw ArchiveEngine.rejected }
        guard size <= ArchiveDirectory.byteLimit else { throw ArchiveDirectory.Failure.limit }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    private static func isTarData(_ data: Data) -> Bool {
        guard data.count >= 263 else { return false }
        let magic = data[257..<262]
        return magic.elementsEqual([0x75, 0x73, 0x74, 0x61, 0x72]) // "ustar"
    }

    private static func isTarCompound(_ url: URL, singleExts: [String]) -> Bool {
        let lower = url.lastPathComponent.lowercased()
        if singleExts.contains(url.pathExtension.lowercased()) { return true }
        return lower.contains(".tar.")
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

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crcTable[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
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
