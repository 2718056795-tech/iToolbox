import Foundation

struct ReviewTable {
    var table: ExtractedTable
    let input: TableReader.Source
}

extension ExtractedTable.PageResult {
    var warnings: [String] {
        omissions.map { item in
            let reason: String
            switch item.reason {
            case .dimensions:
                reason = tr("范围无效或超过 500 行、64 列", "Invalid range or more than 500 rows or 64 columns")
            case .empty:
                reason = tr("未读到文字", "No readable text")
            case .columns:
                reason = tr("未分出至少两列", "Fewer than two columns detected")
            }
            return tr("第 \(item.page) 页 · 表 \(item.number) 未提取", "Page \(item.page) · Table \(item.number) omitted")
                + " · " + reason
        }
    }

    // Workflow outputs cannot carry an undisclosed partial page into later steps.
    func completeTables() throws -> [ExtractedTable] {
        guard omissions.isEmpty else {
            throw MediaFailure(warnings.joined(separator: "\n") + "\n" +
                tr("请分别裁出表格后重试，或在「提取表格」中核对可用部分。",
                   "Crop individual tables and retry, or review the available results in Extract Tables."))
        }
        return tables
    }
}

extension TableReader {
    func batch(_ files: [URL], progress: Progress) async throws -> [ReviewTable] {
        var result: [ReviewTable] = []
        var list = [Source]()
        for file in files {
            let sources = try inputs(for: file, format: file.isPhoto ? .images : .pdf)
            try checkCount(list.count + sources.count)
            list += sources
        }
        progress.totalUnitCount = Int64(list.count)
        for (offset, source) in list.enumerated() {
            try PDFProcessor.check(progress)
            let tables = try await read(source, page: offset + 1)
            guard !tables.isEmpty else {
                throw DocumentIssue(
                    "未在第 \(offset + 1) 个输入页找到表格，请裁边后重试。",
                    "No table on input page \(offset + 1). Crop and retry.")
            }
            result += tables.map { ReviewTable(table: $0, input: source) }
            progress.completedUnitCount += 1
        }
        return result
    }
}
