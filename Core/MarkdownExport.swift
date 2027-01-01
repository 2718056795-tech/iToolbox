import Foundation

/// Write and check a complete UTF-8 document before presenting it to Files.
enum MarkdownExport {
    enum Format: String, CaseIterable, Sendable {
        case markdown = "md", plainText = "txt"
    }

    static func write(_ draft: String, title: String, into folder: URL, format: Format = .markdown) async throws -> URL {
        try Task.checkCancellation()
        guard folder.isFileURL else { throw ImportFailure.writing }
        let content = format == .markdown ? draft : try PlainNoteText.render(draft)
        try Task.checkCancellation()
        guard content.contains(where: { !$0.isWhitespace }) else {
            throw DocumentMarkdown.Failure("笔记内容为空，请先输入文字。")
        }
        return try NoteExportFile.write(content, title: title, into: folder, format: format == .markdown ? .md : .txt)
    }
}

/// Share the same private, verified write and no-overwrite policy for notes
/// and their original timed captions.
enum NoteExportFile {
    enum Format: String { case md, txt, srt, opml }

    static func write(_ content: String, title: String, into folder: URL, format: Format) throws -> URL {
        guard folder.isFileURL else { throw ImportFailure.writing }
        let output = folder.appendingPathComponent(filename(title, format: format), isDirectory: false)
        guard !FileManager.default.fileExists(atPath: output.path) else {
            throw DocumentMarkdown.Failure("已存在同名文件，原件已保留。")
        }
        let temporary = folder.appendingPathComponent(UUID().uuidString, isDirectory: false)
        let bytes = Data(content.utf8)
        var options: Data.WritingOptions = [.withoutOverwriting]
        #if os(iOS)
        options.insert(.completeFileProtection)
        #endif
        do {
            try bytes.write(to: temporary, options: options)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try Task.checkCancellation()
            guard try Data(contentsOf: temporary, options: .mappedIfSafe) == bytes else {
                throw ImportFailure.writing
            }
            try Task.checkCancellation()
            try FileManager.default.moveItem(at: temporary, to: output)
            return output
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let kind = format == .md ? "Markdown" : format.rawValue.uppercased()
            throw DocumentMarkdown.Failure("无法生成完整的 \(kind) 文件，请检查本机可用空间后重试。")
        }
    }

    static func pdfFilename(_ title: String) -> String {
        var stem = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if stem.lowercased().hasSuffix(".pdf") { stem.removeLast(4) }
        return String(filename(stem, format: .txt).dropLast(4)) + ".pdf"
    }

    private static func filename(_ title: String, format: Format) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        var source = title.components(separatedBy: forbidden).joined().trimmingCharacters(in: trim)
        let extensions = format == .srt ? ["srt", "vtt"] : ["md", "markdown", "txt"]
        if let dot = source.lastIndex(of: "."), extensions.contains(source[source.index(after: dot)...].lowercased()) {
            source.removeSubrange(dot...)
        }
        // One visible character can include many scalars. Bound both the
        // display length and the encoded path component, without splitting it.
        var stem = ""
        for character in source.prefix(48) {
            guard stem.utf8.count + character.utf8.count <= 200 else { break }
            stem.append(character)
        }
        stem = stem.trimmingCharacters(in: trim)
        if stem.isEmpty { stem = format == .srt ? "字幕" : "笔记" }
        return stem + "." + format.rawValue
    }
}
