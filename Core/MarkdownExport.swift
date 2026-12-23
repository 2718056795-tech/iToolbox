import Foundation

/// Write and check a complete UTF-8 document before presenting it to Files.
enum MarkdownExport {
    static func write(_ draft: String, title: String, into folder: URL) async throws -> URL {
        try Task.checkCancellation()
        guard draft.contains(where: { !$0.isWhitespace }) else {
            throw DocumentMarkdown.Failure("笔记内容为空，请先输入文字。")
        }
        guard folder.isFileURL else { throw ImportFailure.writing }
        let output = folder.appendingPathComponent(filename(title), isDirectory: false)
        guard !FileManager.default.fileExists(atPath: output.path) else {
            throw DocumentMarkdown.Failure("已存在同名文件，原件已保留。")
        }
        let temporary = folder.appendingPathComponent(UUID().uuidString, isDirectory: false)
        let bytes = Data(draft.utf8)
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
            throw DocumentMarkdown.Failure("无法生成完整的 Markdown 文件，请检查本机可用空间后重试。")
        }
    }

    private static func filename(_ title: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        let source = title.components(separatedBy: forbidden).joined().trimmingCharacters(in: trim)
        // One visible character can include many scalars. Bound both the
        // display length and the encoded path component, without splitting it.
        var stem = ""
        for character in source.prefix(48) {
            guard stem.utf8.count + character.utf8.count <= 200 else { break }
            stem.append(character)
        }
        stem = stem.trimmingCharacters(in: trim)
        return (stem.isEmpty ? "笔记" : stem) + ".md"
    }
}
