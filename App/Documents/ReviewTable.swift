import Foundation

struct ReviewTable {
    var table: ExtractedTable
    let source: URL
    let index: Int
}

extension TableReader {
    func batch(_ files: [URL], progress: Progress) async throws -> [ReviewTable] {
        var result: [ReviewTable] = []
        var list: [(Source, URL, Int)] = []
        for file in files {
            let sources = try inputs(for: file, format: file.isPhoto ? .images : .pdf)
            try checkCount(list.count + sources.count)
            for (index, source) in sources.enumerated() { list.append((source, file, index)) }
        }
        progress.totalUnitCount = Int64(list.count)
        for (source, file, index) in list {
            try PDFProcessor.check(progress)
            let tables = try await read(source)
            guard !tables.isEmpty else {
                throw DocumentIssue(
                    "未在第 \(progress.completedUnitCount+1) 个输入页找到表格，请裁边后重试。",
                    "Table not found on an input page. Crop and retry.")
            }
            for var table in tables {
                table.page = Int(progress.completedUnitCount) + 1
                result.append(ReviewTable(table: table, source: file, index: index))
            }
            progress.completedUnitCount += 1
        }
        return result
    }
}
