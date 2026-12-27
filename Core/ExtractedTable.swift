import Foundation

/// One rectangular worksheet. The page and table indices are one-based,
/// relative to the selection. CSV cannot represent cell spans.
struct ExtractedTable: Sendable {
    struct Cell: Sendable {
        let rows: ClosedRange<Int>
        let columns: ClosedRange<Int>
        let text: String
        var confidence: Float? = nil
    }

    struct Fragment: Sendable {
        let bounds: CGRect
        let text: String
        var confidence: Float? = nil
    }

    struct Position: Sendable, Hashable {
        let row: Int
        let column: Int
    }
    // Prioritize review, never edit a transcript based on a confidence score.
    private static func needsCheck(_ score: Float?) -> Bool {
        guard let score else { return false }
        return score < 0.8
    }

    var page: Int
    let number: Int
    let estimated: Bool
    var rows: [[String]]
    var merged: [Cell] = []
    var flagged: Set<Position> = []

    var width: Int { rows.first?.count ?? 0 }
    var title: String { "第 \(page) 页 · 表 \(number)" }

    static func structured(_ cells: [Cell], page: Int, number: Int) -> Self? {
        guard let lastRow = cells.map(\.rows.upperBound).max(), (0..<500).contains(lastRow),
              let lastColumn = cells.map(\.columns.upperBound).max(), (1..<64).contains(lastColumn),
              cells.allSatisfy({ $0.rows.lowerBound >= 0 && $0.columns.lowerBound >= 0 }),
              cells.contains(where: { !$0.text.isEmpty }) else { return nil }
        var rows = Array(repeating: Array(repeating: "", count: lastColumn + 1), count: lastRow + 1)
        var flagged = Set<Position>()
        // Vision can repeat a spanning cell on each covered row. Accept
        // empty repeats, but never let them erase content. Preserve one
        // transcription and flag disagreements for manual review.
        var merged = [Cell]()
        var geometry = [Position: Int]()
        for cell in cells {
            let r = cell.rows.lowerBound, c = cell.columns.lowerBound
            let position = Position(row: r, column: c)
            if !cell.text.isEmpty {
                if !rows[r][c].isEmpty && rows[r][c] != cell.text {
                    flagged.insert(position)
                } else {
                    rows[r][c] = cell.text
                    if needsCheck(cell.confidence) { flagged.insert(position) }
                }
            }
            if cell.rows.count > 1 || cell.columns.count > 1 {
                if let first = geometry[position] {
                    if merged[first].rows != cell.rows || merged[first].columns != cell.columns {
                        flagged.insert(position)
                    }
                } else {
                    geometry[position] = merged.count
                    merged.append(cell)
                }
            }
        }
        return Self(page: page, number: number, estimated: false, rows: rows, merged: merged, flagged: flagged)
    }

    /// Vision's normalized coordinates start at the bottom left. Group by
    /// baseline, then align to the most populated row, leaving missing cells blank.
    static func estimate(_ input: [Fragment], page: Int) -> Self? {
        let pieces = input.filter { !$0.text.isEmpty && !$0.bounds.isEmpty && !$0.bounds.isInfinite }
            .sorted { $0.bounds.midY > $1.bounds.midY }
        var lines: [[Fragment]] = []
        for piece in pieces {
            let box = piece.bounds
            if let previous = lines.last?.first?.bounds,
               abs(previous.midY - box.midY) < min(previous.height, box.height) * 0.6 {
                lines[lines.count - 1].append(piece)
            } else {
                lines.append([piece])
            }
        }
        guard lines.count <= 500 else { return nil }
        lines = lines.map { $0.sorted { $0.bounds.minX < $1.bounds.minX } }
        guard let anchors = lines.max(by: { $0.count < $1.count }), anchors.count <= 64 else { return nil }
        var flagged = Set<Position>()
        if anchors.count < 2 {
            // Short receipts are often read as one line per item, price at right.
            var pairs = 0
            let rows = lines.enumerated().map { row, line -> [String] in
                let text = line[0].text
                if needsCheck(line[0].confidence) { flagged.insert(Position(row: row, column: 0)) }
                if let split = text.lastIndex(where: \.isWhitespace) {
                    let amount = String(text[text.index(after: split)...])
                    if amount.range(of: #"^[¥￥$€]?[-+]?[0-9]+([.,][0-9]+)*$"#, options: .regularExpression) != nil {
                        pairs += 1
                        if needsCheck(line[0].confidence) { flagged.insert(Position(row: row, column: 1)) }
                        return [String(text[..<split]).trimmingCharacters(in: .whitespaces), amount]
                    }
                }
                return [text, ""]
            }
            return pairs >= 2 ? Self(page: page, number: 1, estimated: true, rows: rows, flagged: flagged) : nil
        }
        let rows = lines.enumerated().map { row, line -> [String] in
            var values = Array(repeating: "", count: anchors.count)
            var next = 0
            for (index, fragment) in line.enumerated() {
                let last = anchors.count - (line.count - index)
                func distance(_ column: Int) -> CGFloat {
                    let a = anchors[column].bounds, b = fragment.bounds
                    return min(abs(a.minX - b.minX), abs(a.midX - b.midX), abs(a.maxX - b.maxX))
                }
                let column = (next...last).min { distance($0) < distance($1) } ?? next
                values[column] = fragment.text
                if needsCheck(fragment.confidence) { flagged.insert(Position(row: row, column: column)) }
                next = column + 1
            }
            return values
        }
        return Self(page: page, number: 1, estimated: true, rows: rows, flagged: flagged)
    }

    /// Always quote cells. Protect spreadsheet readers against formulas,
    /// including leading controls, without changing signed decimal amounts.
    private static func csvField(_ value: String) -> String {
        let clean = value.replacingOccurrences(of: "\0", with: "")
        let check = clean.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        let risky = check.first.map { "=+-@＝＋－＠".contains($0) } ?? false
        let prefix = risky && check.range(of: #"^[+-][0-9]+([.][0-9]+)?$"#, options: .regularExpression) == nil ? "'" : ""
        return "\"" + prefix + clean.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    func csv() -> Data {
        var output = "\u{FEFF}"  // Detect UTF-8 when opened directly by Excel on Windows.
        for row in rows {
            output += row.map(Self.csvField).joined(separator: ",") + "\r\n"
        }
        return Data(output.utf8)
    }
}

extension ExtractedTable {
    /// Only an explicit user request can combine pages. Require a matching,
    /// non-empty header and never remove a body row or split a header span.
    static func joined(_ pages: [Self]) -> Self? {
        // Dropping row zero of a vertically merged heading would turn
        // the next row into ordinary data, even on the very first sheet.
        guard var result = pages.first, pages.count > 1, let header = result.rows.first,
              (1...64).contains(header.count), pages.allSatisfy({ page in
                  (1...500).contains(page.rows.count) && page.merged.allSatisfy {
                      $0.rows.lowerBound >= 0 && $0.rows.upperBound < page.rows.count
                          && $0.columns.lowerBound >= 0 && $0.columns.upperBound < header.count
                          && ($0.rows.lowerBound > 0 || $0.rows.upperBound == 0)
                  }
              }),
              header.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              result.rows.allSatisfy({ $0.count == header.count }) else { return nil }
        for page in pages.dropFirst() {
            guard page.rows.first == header, page.rows.count > 1,
                  page.rows.allSatisfy({ $0.count == header.count }),
                  page.rows.count - 1 <= 500 - result.rows.count else { return nil }
            let offset = result.rows.count - 1
            for cell in page.merged {
                guard cell.rows.upperBound < page.rows.count else { return nil }
                if cell.rows.lowerBound == 0 {
                    guard cell.rows.upperBound == 0 else { return nil }
                    continue
                }
                result.merged.append(Cell(rows:(cell.rows.lowerBound + offset)...(cell.rows.upperBound + offset),
                                          columns:cell.columns, text:cell.text))
            }
            for cell in page.flagged {
                result.flagged.insert(Position(row: cell.row == 0 ? 0 : cell.row + offset, column: cell.column))
            }
            result.rows += page.rows.dropFirst()
        }
        if !result.estimated, pages.contains(where: { $0.estimated }) {
            return Self(page: result.page, number: result.number, estimated: true,
                        rows: result.rows, merged: result.merged, flagged: result.flagged)
        }
        return result
    }
}
