import Foundation
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

/// Only affects the document source in Notes. Selecting an item and
/// confirming in Files gives the user visible feedback before transfer.
enum NoteDocumentOpening: String, CaseIterable, Sendable {
    case confirm, tap

    static let preferenceKey = "noteDocumentOpening"
    static let initial: Self = .confirm
}

/// Hosts can widen a system picker's allowed types. Keep the same rules for
/// the in-app list, file picker, drop and paste, before invoking any decoder.
enum ImportFormat: Sendable, Equatable {
    case pdf, documents, subtitles, audiovisual, images, movies, drive, whisperModel, cad, zemax, codeV
    case localFiles, tableSources, zipArchive, spreadsheetFiles

    // ImportItem can handle either a temporary copy or a scoped URL.
    // A host may override the mode in either direction.
    var supportsDocumentCopy: Bool {
        switch self {
        case .pdf, .documents, .subtitles, .cad, .zemax, .codeV, .drive, .spreadsheetFiles: return true
        case .audiovisual, .images, .movies, .whisperModel, .localFiles, .tableSources, .zipArchive: return false
        }
    }

    // The toggle changes the first provider-copy request only. If a single
    // tap didn't deliver a URL, the explicit scoped retry always uses Open.
    func showsOpenButton(folder: Bool, multiple: Bool, singleTap: Bool, copying: Bool,
                         noteOpening: NoteDocumentOpening = .initial) -> Bool {
        guard !folder, !singleTap else { return false }
        if multiple || self == .pdf { return true }
        return self == .documents && (noteOpening == .confirm || !copying)
    }

    var label: String {
        switch self {
        case .localFiles: return "文件"
        case .zipArchive: return "压缩包"
        case .tableSources: return "PDF 或图片"
        case .spreadsheetFiles: return "CSV / Excel"
        case .pdf: return "PDF"
        case .documents: return "文档"
        case .subtitles: return "字幕"
        case .audiovisual: return "音视频"
        case .images: return "图片"
        case .movies: return "视频"
        case .drive: return "可共享文件"
        case .cad: return "3D 模型"
        case .zemax: return "Zemax（.zmx）"
        case .codeV: return "CODE V（.seq）"
        case .whisperModel: return "Whisper 模型（.bin）"
        }
    }

    private var extensions: [String] {
        switch self {
        case .zipArchive: return ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "tbz2", "xz", "txz", "lzma", "lz4"]
        case .pdf: return ["pdf"]
        case .spreadsheetFiles: return ["csv", "tsv", "xlsx"]
        case .documents: return ["pdf", "docx", "txt", "md", "markdown", "csv", "tsv", "json"]
        case .subtitles: return ["srt", "vtt"]
        case .whisperModel: return ["bin"]
        case .cad: return ["step", "stp", "iges", "igs", "stl", "obj"]
        case .zemax: return ["zmx"]
        case .codeV: return ["seq"]
        default: return []
        }
    }

    #if canImport(UniformTypeIdentifiers)
    var contentTypes: [UTType] {
        switch self {
        case .tableSources: return [.pdf, .image]
        case .zipArchive:
            var seen = Set<String>()
            var matches: [UTType] = []
            for base in [UTType.archive, .zip, .gzip, .bz2] {
                if seen.insert(base.identifier).inserted { matches.append(base) }
            }
            for ext in extensions {
                var candidates = UTType.types(tag: ext, tagClass: .filenameExtension, conformingTo: nil)
                if let preferred = UTType(filenameExtension: ext) { candidates.append(preferred) }
                for type in candidates {
                    guard ![UTType.item, .data, .content, .text, .directory, .folder].contains(type),
                          seen.insert(type.identifier).inserted else { continue }
                    matches.append(type)
                }
            }
            return matches
        case .localFiles: return [.data]
        case .pdf: return [.pdf]
        case .documents, .subtitles, .whisperModel, .cad, .zemax, .codeV, .spreadsheetFiles:
            // More than one installed app can declare a type for a suffix.
            // Include those aliases and the dynamic type for unregistered files.
            var seen = Set<String>()
            var matches = [UTType]()
            for ext in extensions {
                var candidates = UTType.types(tag: ext, tagClass: .filenameExtension, conformingTo: nil)
                if let preferred = UTType(filenameExtension: ext) { candidates.append(preferred) }
                // The guest bundle may declare these types even when the
                // host's system registry has not indexed those declarations.
                if ext == "zmx", let type = UTType("tech.itoolbox.zemax-zmx") { candidates.append(type) }
                if ext == "seq", let type = UTType("tech.itoolbox.codev-seq") { candidates.append(type) }
                for type in candidates {
                    guard ![UTType.item, .data, .content, .text, .directory, .folder].contains(type),
                          type != .plainText || ext == "txt",
                          seen.insert(type.identifier).inserted else { continue }
                    matches.append(type)
                }
            }
            return matches
        case .audiovisual: return [.audio, .movie]
        case .images: return [.image]
        case .movies: return [.movie]
        case .drive: return [.data]
        }
    }
    #endif

    func accepts(_ url: URL) -> Bool {
        guard url.isFileURL, !url.hasDirectoryPath else { return false }
        if self == .localFiles { return !url.lastPathComponent.isEmpty && !url.lastPathComponent.hasPrefix(".") }
        if self == .drive { return DriveRequest.validName(url.lastPathComponent) }
        let ext = url.pathExtension.lowercased()
        guard !ext.isEmpty else { return false }
        if !extensions.isEmpty { return extensions.contains(ext) }
        // These standard photo and PDF suffixes do not need a registry
        // round trip for every row. The decoder still checks the actual data.
        if self == .tableSources && ext == "pdf" { return true }
        if (self == .tableSources || self == .images) && ["png", "jpg", "jpeg"].contains(ext) { return true }
        #if canImport(UniformTypeIdentifiers)
        guard let type = UTType(filenameExtension: ext) else { return false }
        return contentTypes.contains { type.conforms(to: $0) }
        #else
        return false
        #endif
    }

    func validate(_ url: URL) throws {
        guard !url.hasDirectoryPath else { throw ImportFailure.directory }
        guard !accepts(url) else { return }
        switch self {
        case .spreadsheetFiles:
            throw ImportFailure.message("请选择 CSV、TSV 或 XLSX 文件。旧版 XLS 请先另存为 XLSX。")
        case .documents where url.pathExtension.lowercased() == "doc":
            throw ImportFailure.message("旧版 Word 文件请先在 Word 中另存为 DOCX。")
        case .documents:
            throw ImportFailure.message("请选择 PDF、DOCX、TXT、Markdown、JSON、CSV 或 TSV 文件。")
        case .subtitles:
            throw ImportFailure.message("请选择 SRT 或 WebVTT 字幕。")
        case .zemax:
            throw ImportFailure.message("请选择 .zmx 文件。读取 .seq 文件请切换到 CODE V。")
        case .codeV:
            throw ImportFailure.message("请选择 .seq 文件。读取 .zmx 文件请切换到 Zemax。")
        case .drive:
            guard url.isFileURL else { throw DriveFileError.unsupported }
            try DriveFile.validateName(url.lastPathComponent)
        default:
            throw ImportFailure.message("这里只能导入\(label)文件。")
        }
    }

    /// Only a document the user explicitly chose may be probed. Folder
    /// listings remain name-only and never open unrelated files.
    func importName(for url: URL) throws -> URL {
        guard url.isFileURL else { throw ImportFailure.unavailable }
        // A host may return a temporary copy even for an in-place request.
        // Recovery is about the returned name, independent of asCopy. Generic
        // file transfers must preserve a literal .tmp or .temp suffix.
        let recover = supportsDocumentCopy || self == .images || self == .tableSources || self == .zipArchive
        if recover, self != .drive, !url.hasDirectoryPath {
            let temporary = ["tmp", "temp"].contains(url.pathExtension.lowercased())
            let candidate = temporary ? url.deletingPathExtension() : url
            if temporary, accepts(candidate) { return candidate }
            if candidate.pathExtension.isEmpty {
                // Defer content checks to the worker holding the selected
                // handle. A missing suffix alone never identifies a note.
                if self == .documents { return candidate }
                if self == .pdf { return candidate.appendingPathExtension("pdf") }
            }
        }
        try validate(url)
        return url
    }

    /// Limit the temporary copy as well as the subsequent parser. PDF editing
    /// and media processing have their own page / duration limits.
    func megabyteLimit(for file: URL) -> Int? {
        switch self {
        case .spreadsheetFiles: return file.pathExtension.lowercased() == "xlsx" ? 16 : 4
        case .subtitles: return 4
        case .whisperModel: return 182
        case .zemax, .codeV: return 8
        case .cad: return 24
        case .drive: return DriveRequest.fileLimit / 1_048_576
        case .documents:
            switch file.pathExtension.lowercased() {
            // Until an anonymous selection is identified, cap it at the
            // largest supported type. Recheck before copying a DOCX.
            case "", "pdf": return 128
            case "docx": return 32
            default: return 4
            }
        default: return nil
        }
    }

    func checkSize(_ bytes: Int64, for file: URL) throws {
        if let limit = megabyteLimit(for: file), bytes > Int64(limit) * 1_048_576 {
            throw ImportFailure.message("此类文件最多支持 \(limit) MB，请先拆分文件。")
        }
    }
}

/// Start with a provider copy for eligible tools. This avoids asking Files
/// for a persistent in-place URL first. Change modes only on explicit reopen
/// after an unanswered request or an unreadable source, never retry in
/// the background.
struct PickerTransfer {
    /// Shared only by the files of one picker response. A worker can report
    /// a lost read after the delegate returned. Keep no URL or grant here.
    final class ReadStatus: @unchecked Sendable {
        private let lock = NSLock()
        private var lost = false

        var failed: Bool { lock.withLock { lost } }
        func markFailed() { lock.withLock { lost = true } }
    }

    private var primary: ImportFormat?
    private var read: ReadStatus?

    /// An explicit retry depends on delivery, never on the display preference.
    func needsAlternateRead(for format: ImportFormat) -> Bool {
        primary == format && (read?.failed ?? true)
    }

    mutating func begin(_ format: ImportFormat, folder: Bool) -> Bool {
        // No response, or a URL that failed on the worker. Detach the old
        // status before presenting so late failures cannot affect this pick.
        let retry = needsAlternateRead(for: format)
        read = nil
        guard !folder && format.supportsDocumentCopy else {
            primary = nil
            return false
        }
        primary = retry ? nil : format
        return !retry
    }

    // Files reports the same cancellation when a user dismisses an empty
    // picker or a stuck copy. On their next explicit selection, try the
    // other transfer, including in Notes. Both paths create a private copy.
    @discardableResult
    mutating func finish(receivedURL: Bool) -> ReadStatus? {
        guard receivedURL, primary != nil else { return nil }
        let status = ReadStatus()
        read = status
        return status
    }
}

enum ImportFailure: LocalizedError {
    case directory, unavailable, empty, writing, message(String)

    var errorDescription: String? {
        switch self {
        case .directory: return "请选择普通文件。要筛选文件夹内的内容，请用「按文件夹筛选」。"
        case .unavailable: return "无法读取文件。请在「文件」中下载原件，再重新选择或拷贝后粘贴。"
        case .empty: return "文件为空，请确认原件已下载完整。"
        case .writing: return "无法保存临时副本，请检查 iPhone 的可用空间。"
        case .message(let reason): return reason
        }
    }
}
