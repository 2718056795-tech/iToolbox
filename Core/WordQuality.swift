import Foundation

/// Structured conversion check. Counts come from the laid-out page, not from
/// the original PDF text, so a private sample never needs to be stored.
struct WordQualityReport: Equatable, Sendable {
    var pages = 0
    var nativeImages = 0
    var vectorShapes = 0
    var editableParagraphs = 0
    var tables = 0
    var scannedPages = 0
    var overflowWarnings: [String] = []

    mutating func add(_ page: WordPage) throws {
        add(page, layout: try WordLayout(page))
    }

    mutating func add(_ page: WordPage, layout: WordLayout) {
        pages += 1
        nativeImages += page.graphics.count
        vectorShapes += page.shapes.count
        var index = 0
        var paragraphs = 0
        var tableCount = 0
        while index < layout.rows.count {
            let row = layout.rows[index]
            if let pair = layout.stackedValue(at: index) {
                tableCount += 1
                paragraphs += 3
                index = pair.end
            } else if row.cells.count == 1 {
                if row.cells[0].runs.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                    paragraphs += 1
                }
                index += 1
            } else {
                let table = layout.table(at: index)
                tableCount += 1
                for item in layout.rows[index..<table.end] {
                    paragraphs += item.cells.filter { cell in
                        cell.runs.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    }.count
                }
                index = table.end
            }
        }
        editableParagraphs += paragraphs
        tables += tableCount
        if page.lines.isEmpty { scannedPages += 1 }
        if let last = layout.rows.last, last.top + last.height > layout.height {
            overflowWarnings.append("第 \(pages) 页内容超出页面底边")
        }
        if page.graphics.contains(where: { $0.rect.maxY > page.points.height + 1 || $0.rect.maxX > page.points.width + 1 }) {
            overflowWarnings.append("第 \(pages) 页有图片超出页面")
        }
    }

    var summary: String {
        var text = "共 \(pages) 页，图像块 \(nativeImages) 个，矢量图形 \(vectorShapes) 个，可编辑段落 \(editableParagraphs) 段，表格 \(tables) 个。"
        if scannedPages > 0 {
            text += "其中 \(scannedPages) 页没有可提取文字，需要整页识字才能编辑。"
        }
        if !overflowWarnings.isEmpty {
            text += overflowWarnings.joined(separator: " ")
        }
        return text
    }
}
