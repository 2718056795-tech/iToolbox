import Foundation

/// Only an explicit file selection uses this path. A copied file is read
/// once. Columns, rows, leading zeros and empty interior records are kept.
enum SpreadsheetFiles {
    static let limit = 30
    static let byteLimit = 8 * 1024 * 1024
    static let invalid = DocumentMarkdown.Failure("无法读取表格。请选择完整的 CSV、TSV 或普通 XLSX 数据表。")
    static let oversized = DocumentMarkdown.Failure("请分批选择。每表最多 500 行、64 列，每批最多 30 张表和 12 万格。")
    static let unsupported = DocumentMarkdown.Failure(
        "此工作簿包含不支持的内容。请在 Excel 中取消隐藏、筛选和合并，将公式及特殊格式粘贴为文本，或另存为 CSV。")

    struct Selection {
        let tables: [ExtractedTable]
        let labels: [String]
    }

    static func read(_ urls: [URL], displayNames: [String] = []) throws -> Selection {
        guard !urls.isEmpty, urls.count <= limit else { throw oversized }
        var tables = [ExtractedTable]()
        var labels = [String]()
        var cells = 0
        var bytes = 0
        for (offset, source) in urls.enumerated() {
            try Task.checkCancellation()
            do {
                try ImportFormat.spreadsheetFiles.validate(source)
                var file = source
                file.removeAllCachedResourceValues()
                let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true,
                      let size = info.fileSize, size > 0 else { throw invalid }
                try ImportFormat.spreadsheetFiles.checkSize(Int64(size), for: file)
                let data = try Data(contentsOf: file, options: .mappedIfSafe)
                guard data.count == size else { throw invalid }
                let ext = file.pathExtension.lowercased()
                let proposed = displayNames.indices.contains(offset) ? displayNames[offset] : file.lastPathComponent
                let visible: String
                if let label = DocumentFilename.sourceLabel(proposed), (label as NSString).pathExtension.lowercased() == ext {
                    visible = label
                } else {
                    visible = "文件 \(offset + 1) · \(ext.uppercased())"
                }
                func append(_ raw: [[String]], _ label: String?) throws {
                    let width = raw.map(\.count).max() ?? 0
                    guard (1...500).contains(raw.count), (1...64).contains(width),
                          tables.count < limit, cells + width * raw.count <= 120_000 else { throw oversized }
                    var rows = [[String]]()
                    for row in raw {
                        try Task.checkCancellation()
                        for value in row {
                            bytes += value.utf8.count
                            guard value.utf16.count <= 32767, bytes <= byteLimit else {
                                throw DocumentMarkdown.Failure("文字过长。单格最多 32767 个 UTF-16 单元，每批最多 8 MB 文字。")
                            }
                        }
                        rows.append(row + Array(repeating: "", count: width - row.count))
                    }
                    guard rows.contains(where: { $0.contains(where: { !$0.isEmpty }) })
                    else { throw DocumentMarkdown.Failure("表格中没有可读取的数据。") }
                    let suffix = DocumentFilename.sourceLabel(label).map { " · " + $0 } ?? ""
                    labels.append(visible + suffix)
                    tables.append(ExtractedTable(page: tables.count + 1, number: 1, estimated: false, rows: rows))
                    cells += width * raw.count
                }
                if ext == "xlsx" {
                    try WorkbookValues.read(data, append: append)
                } else {
                    try append(DocumentMarkdown.delimitedRows(data, tab: ext == "tsv"), nil)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                let reason = (error as? DocumentMarkdown.Failure)?.errorDescription ??
                    (error as? ImportFailure)?.errorDescription ?? invalid.localizedDescription
                throw DocumentMarkdown.Failure("第 \(offset + 1) 个文件 · \(reason)")
            }
        }
        try Task.checkCancellation()
        guard !tables.isEmpty else { throw invalid }
        return Selection(tables: tables, labels: labels)
    }
}
