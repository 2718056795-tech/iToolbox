import Foundation

/// A private snapshot for a system handoff. It must outlive the source preview,
/// and must not be swept up when the app clears its interactive document jobs.
final class DocumentHandoff: Sendable {
    let folder: URL

    init() throws {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        do {
            folder = try DocumentDisk.directory(url)
        } catch {
            DocumentDisk.clean(url)
            throw error
        }
    }

    deinit { DocumentDisk.clean(folder) }

    /// Check the byte budget before copying, then pin that version through
    /// OpenedImport. Never use an outside filename as a destination path.
    func snapshot(_ url: URL, pdf: Bool, remaining: Int = .max) throws -> URL {
        try Task.checkCancellation()
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else {
            throw DocumentIssue(
                "请先把文件存到本机，再重新选择。", "Save the file locally, then select it again.")
        }
        let access = FileAccess(url: url)
        let version = try OpenedImport.Version(at: url)
        guard version.length <= Int64(remaining) else { throw Self.tooLarge }
        let input = try OpenedImport(
            url, format: .localFiles, suggestedName: pdf ? "Input.pdf" : "Input.dat",
            access: access, expected: version)
        return try input.copy(into: folder)
    }

    static let tooLarge = DocumentIssue(
        "文件超过快捷指令的大小上限。请分批处理，或在应用内打开。",
        "This exceeds the shortcut file limit. Use smaller batches or open the files in the app.")
}
