import Foundation

/// A separate representation of the same read-only report. Values that
/// look like prices, numbers, dates or formulas must remain verbatim text.
enum CodeWorkbook {
    static func write(_ report: BarcodeReport, into folder: URL, chinese: Bool) throws -> URL {
        let tables = try pages(report, chinese: chinese)
        return try ExcelWorkbook.write(tables, into: folder, textColumns: [1, 3, 4, 5])
    }

    static func pages(_ report: BarcodeReport, chinese: Bool) throws -> [ExtractedTable] {
        guard report.count > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let header = chinese
            ? ["序号", "来源", "页码", "码制", "内容", "说明"]
            : ["No.", "Source", "Page", "Format", "Payload", "Notes"]
        var rows = [header]
        var sheets = [ExtractedTable]()
        var sequence = 0
        func finishSheet() {
            sheets.append(ExtractedTable(page: sheets.count + 1, number: 1, estimated: false, rows: rows))
            rows = [header]
        }
        func append(_ fields: [String]) {
            if rows.count == 500 { finishSheet() }
            rows.append(fields)
        }
        for sheet in report.sheets {
            try Task.checkCancellation()
            let page = sheet.page.map { String($0) } ?? ""
            var notices = [String]()
            if sheet.requestFailed { notices.append(chinese ? "部分识别请求失败" : "Incomplete scan") }
            if sheet.usedFallback { notices.append(chinese ? "备用识别" : "Fallback scan") }
            if sheet.unreadable > 0 {
                notices.append((chinese ? "无法解码" : "Unreadable") + " × " + String(sheet.unreadable))
            }
            if sheet.codes.isEmpty && notices.isEmpty { notices.append(chinese ? "未检测到码" : "No code detected") }
            let note = notices.joined(separator: " · ")
            if sheet.codes.isEmpty { append(["", sheet.source, page, "", "", note]) }
            for code in sheet.codes {
                try Task.checkCancellation()
                sequence += 1
                append([String(sequence), sheet.source, page, code.label, code.payload, note])
            }
        }
        if rows.count > 1 { finishSheet() }
        return sheets
    }
}
