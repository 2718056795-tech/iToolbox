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
    // Keep the original readings available until a reviewer resolves a discrepancy.
    var readings: [Position: [String]] = [:]
    var conflictingMerges: Set<Position> = []

    var width: Int { rows.first?.count ?? 0 }
    var title: String { "第 \(page) 页 · 表 \(number)" }

    mutating func correct(_ position: Position, to text: String) {
        rows[position.row][position.column] = text
        readings[position] = nil
        if !conflictingMerges.contains(position) { flagged.remove(position) }
    }

    /// Explicit recovery keeps the editable grid and all unrelated spans.
    mutating func unmergeConflicts() {
        let conflicts = conflictingMerges
        merged.removeAll { conflicts.contains(Position(row: $0.rows.lowerBound, column: $0.columns.lowerBound)) }
        conflictingMerges.removeAll()
    }

    /// A rejected candidate must still consume its Vision ordinal, even when
    /// other tables on the same page are valid.
    struct PageResult: Sendable {
        enum Rejection: Sendable, Equatable {
            case dimensions, empty, columns
        }
        struct Omission: Sendable, Equatable {
            let page: Int
            let number: Int
            let reason: Rejection
        }
        var tables = [ExtractedTable]()
        var omissions = [Omission]()

        mutating func append(_ cells: [Cell], page: Int) {
            let number = tables.count + omissions.count + 1
            if let table = ExtractedTable.structured(cells, page: page, number: number) {
                tables.append(table)
            } else {
                let reason: Rejection
                if cells.contains(where: {
                    $0.rows.lowerBound < 0 || $0.rows.upperBound >= 500 ||
                    $0.columns.lowerBound < 0 || $0.columns.upperBound >= 64
                }) { reason = .dimensions }
                else if cells.allSatisfy({ $0.text.isEmpty }) { reason = .empty }
                else { reason = .columns }
                omissions.append(Omission(page: page, number: number, reason: reason))
            }
        }
    }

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
        struct Span: Hashable {
            let rows: ClosedRange<Int>
            let columns: ClosedRange<Int>
        }
        var spans = Set<Span>()
        var anchors = Set<Position>()
        var singles = Set<Position>()
        var readings = [Position: [String]]()
        var conflicts = Set<Position>()
        var occupied = [Position: Position]()
        for cell in cells {
            let r = cell.rows.lowerBound, c = cell.columns.lowerBound
            let position = Position(row: r, column: c)
            if !cell.text.isEmpty {
                if !rows[r][c].isEmpty && rows[r][c] != cell.text {
                    flagged.insert(position)
                    if readings[position] == nil { readings[position] = [rows[r][c]] }
                    if readings[position]?.contains(cell.text) == false { readings[position]?.append(cell.text) }
                } else {
                    rows[r][c] = cell.text
                    if needsCheck(cell.confidence) { flagged.insert(position) }
                }
            }
            guard cell.rows.count > 1 || cell.columns.count > 1 else {
                if !cell.text.isEmpty { singles.insert(position) }
                continue
            }
            guard spans.insert(Span(rows: cell.rows, columns: cell.columns)).inserted else { continue }
            if anchors.insert(position).inserted { merged.append(cell) }
            else { conflicts.insert(position) }
            // Check every distinct footprint, including alternate spans at the
            // same anchor. Repair must not depend on Vision's observation order.
            for i in cell.rows {
                for j in cell.columns {
                    let covered = Position(row: i, column: j)
                    if let previous = occupied[covered] {
                        conflicts.insert(previous)
                        conflicts.insert(position)
                    } else {
                        occupied[covered] = position
                    }
                }
            }
        }
        conflicts.formUnion(anchors.intersection(singles))
        for (position, owner) in occupied where position != owner && !rows[position.row][position.column].isEmpty {
            conflicts.insert(owner)
            flagged.insert(position)
        }
        flagged.formUnion(conflicts)
        var table = Self(page: page, number: number, estimated: false, rows: rows, merged: merged,
                         flagged: flagged, readings: readings, conflictingMerges: conflicts)
        table.checkDetachedSigns()
        return table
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
            var readings = [Position: [String]]()
            let rows = lines.enumerated().map { row, line -> [String] in
                let text = line[0].text
                let label = Position(row: row, column: 0), price = Position(row: row, column: 1)
                if needsCheck(line[0].confidence) { flagged.insert(label) }
                guard let pair = receipt(text) else { return [text, ""] }
                pairs += 1
                if pair.review {
                    flagged.insert(label)
                    readings[price] = [text]
                }
                if flagged.contains(label) { flagged.insert(price) }
                return [pair.name, pair.amount]
            }
            return pairs >= 2 ? Self(page: page, number: 1, estimated: true, rows: rows,
                                     flagged: flagged, readings: readings) : nil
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
        var table = Self(page: page, number: 1, estimated: true, rows: rows, flagged: flagged)
        table.checkDetachedSigns()
        return table
    }

    /// A dash in an adjacent cell can mean either a missing quantity or a
    /// negative price. Keep the column boundaries and require a review.
    private mutating func checkDetachedSigns() {
        for (i, row) in rows.enumerated() {
            for j in row.indices.dropFirst() {
                let prior = row[j - 1]
                guard let sign = prior.last, "-−－﹣–—+＋".contains(sign),
                      prior.count == 1 || prior.dropLast().last?.isWhitespace == true,
                      let start = row[j].first, start.isNumber || "¥￥$€".contains(start) else { continue }
                let amount = Position(row: i, column: j)
                flagged.insert(Position(row: i, column: j - 1))
                flagged.insert(amount)
                readings[amount, default: []].append(prior + " " + row[j])
            }
        }
    }

    /// Read the entire money suffix. A detached minus or a group of thousands
    /// belongs to the amount, even when Vision inserted a space. A quantity
    /// followed by a price can look similar, so keep the source for review.
    private static func receipt(_ text: String) -> (name: String, amount: String, review: Bool)? {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count > 1, let last = words.last, last.last?.isNumber == true else { return nil }
        let symbols = "¥￥$€-+−－＋"
        var start = words.count - 1
        while start > 0 && words[start - 1].allSatisfy({ "0123456789.,".contains($0) || symbols.contains($0) }) {
            start -= 1
        }
        let suffix = words[start...].joined(separator: " ")
        let pattern = #"^(?:[¥￥$€] ?[-+−－＋]?|[-+−－＋] ?[¥￥$€]?)? ?(?:[0-9]{1,3}(?: [0-9]{3})+(?:[.,][0-9]+)?|[0-9]+(?:[.,][0-9]+)*)$"#
        let name = String(text[..<words[start].startIndex]).trimmingCharacters(in: .whitespaces)
        guard let tail = name.last, !"-−－—–﹣+".contains(tail),
              suffix.range(of: pattern, options: .regularExpression) != nil else {
            // Do not promote the last token of an ambiguous line to a price.
            guard start < words.count - 1 || last.first?.isNumber == true else { return nil }
            return (text, "", true)
        }
        let amount = suffix.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "－", with: "-")
            .replacingOccurrences(of: "＋", with: "+")
        return (name, amount, amount != suffix)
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
        guard var result = pages.first, pages.count > 1, let header = result.rows.first else { return nil }
        let heading = result.headerSpans
        guard (1...64).contains(header.count), pages.allSatisfy({ page in
                  page.conflictingMerges.isEmpty && page.headerSpans == heading &&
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
            for (cell, values) in page.readings {
                let target = Position(row: cell.row == 0 ? 0 : cell.row + offset, column: cell.column)
                for value in values where result.readings[target]?.contains(value) != true {
                    result.readings[target, default: []].append(value)
                }
            }
            result.rows += page.rows.dropFirst()
        }
        if !result.estimated, pages.contains(where: { $0.estimated }) {
            return Self(page: result.page, number: result.number, estimated: true,
                        rows: result.rows, merged: result.merged, flagged: result.flagged, readings: result.readings)
        }
        return result
    }

    private var headerSpans: Set<ClosedRange<Int>> {
        Set(merged.filter { $0.rows.lowerBound == 0 && $0.columns.lowerBound != $0.columns.upperBound }.map(\.columns))
    }
}
