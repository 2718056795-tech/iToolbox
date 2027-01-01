import Foundation

/// Exact decimal syntax shared by OCR repair, CSV and XLSX. A comma on its
/// own can be a decimal separator or part of an identifier (e.g. "1,024").
/// Only accept thousands groups when there is also an explicit decimal point.
struct TableNumber {
    // 15 digits, up to 4 grouping commas, a point and a 3-byte minus.
    static let byteLimit = 23
    let canonical: String
    let places: Int

    init?(_ text: String) {
        guard text.utf8.count <= Self.byteLimit, let first = text.first else { return nil }
        let negative = "-−－﹣".contains(first)
        let body = text.dropFirst(negative ? 1 : 0)
        let parts = body.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        let groups = parts[0].split(separator: ",", omittingEmptySubsequences: false)
        func digits(_ part: Substring) -> Bool {
            !part.isEmpty && part.utf8.allSatisfy { (48...57).contains($0) }
        }
        guard groups.allSatisfy(digits), parts.count == 1 || digits(parts[1]) else { return nil }
        if groups.count > 1 {
            guard parts.count == 2, groups[0].count <= 3,
                  groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        }
        let whole = groups.joined()
        places = parts.count == 2 ? parts[1].count : 0
        // Retain leading zeros and values that Excel would round as text.
        guard whole.count == 1 || whole.first != "0", whole.count + places <= 15 else { return nil }
        let fraction = places > 0 ? "." + parts[1] : ""
        canonical = (negative ? "-" : "") + whole + fraction
    }
}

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
        var original: String? = nil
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
        table.checkAmounts()
        return table
    }

    /// Vision's normalized coordinates start at the bottom left. Group by
    /// baseline, then align to the most populated row, leaving missing cells blank.
    static func estimate(_ input: [Fragment], page: Int) -> Self? {
        let pieces = input.filter { !$0.text.isEmpty && !$0.bounds.isEmpty && !$0.bounds.isInfinite }
            .sorted { $0.bounds.midY > $1.bounds.midY }
        var lines: [[Fragment]] = []
        var baseline: Fragment?
        for piece in pieces {
            if let previous = baseline, sameLine(previous, piece) {
                lines[lines.count - 1].append(piece)
                if sign(previous.text) { baseline = piece }
            } else {
                lines.append([piece])
                baseline = piece
            }
        }
        guard lines.count <= 500 else { return nil }
        lines = lines.map { $0.sorted { $0.bounds.minX < $1.bounds.minX } }
        reconcileAmounts(&lines)
        guard let anchors = lines.max(by: { $0.count < $1.count }), anchors.count <= 64 else { return nil }
        var flagged = Set<Position>()
        var readings = [Position: [String]]()
        if anchors.count < 2 {
            // Short receipts are often read as one line per item, price at right.
            var pairs = 0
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
            guard pairs >= 2 else { return nil }
            var table = Self(page: page, number: 1, estimated: true, rows: rows, flagged: flagged, readings: readings)
            table.checkAmounts()
            return table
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
                let position = Position(row: row, column: column)
                if needsCheck(fragment.confidence) || fragment.original != nil { flagged.insert(position) }
                if let original = fragment.original { readings[position] = [original] }
                next = column + 1
            }
            return values
        }
        var table = Self(page: page, number: 1, estimated: true, rows: rows, flagged: flagged, readings: readings)
        table.checkAmounts()
        return table
    }

    private static let signs = "-−－﹣–—+＋"
    private static func sign(_ text: String) -> Bool {
        text.utf8.count <= 3 && text.count == 1 && signs.contains(text)
    }

    private static func trailingSign(_ text: String) -> Bool {
        guard let last = text.last else { return false }
        if signs.contains(last) { return true }
        guard "¥￥$€".contains(last), let prior = text.dropLast().last(where: { !$0.isWhitespace }) else { return false }
        return signs.contains(prior)
    }

    /// A short minus has very little height of its own. Use the enclosing
    /// text band for that mark, without widening the tolerance between rows.
    private static func sameLine(_ a: Fragment, _ b: Fragment) -> Bool {
        let delta = abs(a.bounds.midY - b.bounds.midY)
        if delta < min(a.bounds.height, b.bounds.height) * 0.6 { return true }
        if sign(a.text) { return delta + a.bounds.height / 2 <= b.bounds.height / 2 }
        if sign(b.text) { return delta + b.bounds.height / 2 <= a.bounds.height / 2 }
        return false
    }

    private static func splitSeparator(_ left: String, _ right: String) -> Bool {
        guard let end = left.last, let start = right.first else { return false }
        return (".,".contains(end) && start.isNumber && left.dropLast().last?.isNumber == true)
            || (end.isNumber && ".,".contains(start) && right.dropFirst().first?.isNumber == true)
    }

    private static func close(_ left: Fragment, _ right: Fragment) -> Bool {
        let gap = right.bounds.minX - left.bounds.maxX
        return gap >= -0.1 * right.bounds.height && gap <= 0.3 * right.bounds.height && sameLine(left, right)
    }

    /// A split amount must not define a new column for the whole page.
    /// Require an independent layout, a tight gap and an explicit sign or
    /// separator. Two complete numbers may be quantity and unit price.
    private static func reconcileAmounts(_ lines: inout [[Fragment]]) {
        guard let width = lines.map(\.count).max(), (3...64).contains(width) else { return }
        let references = lines.filter { $0.count == width - 1 }
        guard !references.isEmpty else { return }
        let widest = lines.indices.filter { lines[$0].count == width }
        var repairs = [(row: Int, index: Int, amount: Fragment)]()
        for r in widest {
            let line = lines[r]
            let candidates = line.indices.dropFirst().filter { i in
                let left = line[i - 1], right = line[i]
                guard close(left, right),
                      left.text.utf8.count + right.text.utf8.count <= TableNumber.byteLimit else { return false }
                return sign(left.text) || splitSeparator(left.text, right.text)
                    || (TableNumber(left.text) != nil && TableNumber(right.text) != nil)
            }
            guard candidates.count == 1, let i = candidates.first else { return }
            let left = line[i - 1], right = line[i]
            let box = left.bounds.union(right.bounds)
            let aligned = references.contains { reference in
                reference.indices.allSatisfy { c in
                    let a = reference[c].bounds
                    let b = c == i - 1 ? box : line[c < i ? c : c + 1].bounds
                    return min(a.maxX, b.maxX) - max(a.minX, b.minX) >= min(a.width, b.width) / 2
                }
            }
            guard aligned else { return }
            let source = left.text + " " + right.text
            if sign(left.text) {
                // Two overlapping text bands can both contain a tiny minus.
                for other in [r - 1, r + 1] where lines.indices.contains(other) {
                    if lines[other].contains(where: { close(left, $0) && TableNumber($0.text) != nil }) { return }
                }
            } else if !splitSeparator(left.text, right.text) {
                if widest.count == 1 { lines[r][i].original = source }
                return
            }
            guard let amount = TableNumber(left.text + right.text) else { return }
            let score = [left.confidence, right.confidence].compactMap { $0 }.min()
            let joined = Fragment(bounds: box, text: amount.canonical, confidence: score, original: source)
            repairs.append((r, i, joined))
        }
        // Any intact row of this width (including a quantity or sign column)
        // vetoes the layout change. Do not partially shift the other rows.
        for repair in repairs {
            lines[repair.row][repair.index - 1] = repair.amount
            lines[repair.row].remove(at: repair.index)
        }
    }

    /// In a structured grid a dash can denote a missing quantity. Keep
    /// the original cells editable and show the combined reading for review.
    private mutating func checkAmounts() {
        for (i, row) in rows.enumerated() {
            var previous: Int?
            for j in row.indices where !row[j].isEmpty {
                let value = row[j], position = Position(row: i, column: j)
                if let k = previous, let start = value.first,
                   (Self.trailingSign(row[k]) && (start.isNumber || "¥￥$€".contains(start)))
                    || Self.splitSeparator(row[k], value) {
                    let source = row[k] + " " + value
                    flagged.insert(Position(row: i, column: k))
                    flagged.insert(position)
                    if readings[position]?.contains(source) != true { readings[position, default: []].append(source) }
                }
                if (previous == nil && Self.sign(value) && row.dropFirst(j + 1).allSatisfy(\.isEmpty))
                    || (value.contains(",") && value.allSatisfy({ "0123456789.,-−－﹣".contains($0) })
                        && TableNumber(value) == nil) {
                    flagged.insert(position)
                    if readings[position] == nil { readings[position] = [value] }
                }
                previous = j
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
        if trailingSign(name) { return (text, "", true) }
        // Vision can also put the two pieces in one observation. Only
        // close a gap at an explicit separator, never between plain digits.
        if !name.isEmpty, words.count - start == 2,
           splitSeparator(String(words[start]), String(last)),
           let number = TableNumber(String(words[start]) + last) {
            return (name, number.canonical, true)
        }
        guard !name.isEmpty, suffix.range(of: pattern, options: .regularExpression) != nil else {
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
    private static func csvField(_ value: String, preserve: Bool) -> String {
        if !preserve, let number = TableNumber(value) { return "\"\(number.canonical)\"" }
        let clean = value.replacingOccurrences(of: "\0", with: "")
        let check = clean.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        let risky = check.first.map { "=+-@＝＋－＠".contains($0) } ?? false
        let prefix = risky && check.range(of: #"^[+-][0-9]+([.][0-9]+)?$"#, options: .regularExpression) == nil ? "'" : ""
        return "\"" + prefix + clean.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func csvLine(_ row: [String], preserve: Bool) -> String {
        row.map { csvField($0, preserve: preserve) }.joined(separator: ",") + "\r\n"
    }

    func csv(preserveSpelling: Bool = false) -> Data {
        var output = "\u{FEFF}"
        for row in rows { output += Self.csvLine(row, preserve: preserveSpelling) }
        return Data(output.utf8)
    }

    private struct CSVLimit: LocalizedError {
        var errorDescription: String? { "CSV 文字过长，请缩短单元格内容或分表导出。" }
    }

    /// Deliver the same escaped CSV as the in-memory helper, but hold only
    /// one row at a time. The caller owns the final publication move.
    func stageCSV(at url: URL, preserveSpelling: Bool = false,
                  check: () throws -> Void = {}) throws -> Int {
        try Task.checkCancellation()
        try check()
        var options: Data.WritingOptions = [.withoutOverwriting]
        #if os(iOS)
        options.insert(.completeFileProtection)
        #endif
        try Data().write(to: url, options: options)
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: url) } }
        let file = try FileHandle(forWritingTo: url)
        var count = 0
        let maximum = 24 * 1024 * 1024
        do {
            // UTF-8 BOM for spreadsheets opened directly by desktop Excel.
            let marker = Data("\u{FEFF}".utf8)
            try file.write(contentsOf: marker)
            count += marker.count
            for row in rows {
                try Task.checkCancellation()
                try check()
                var size = 0
                for value in row {
                    guard value.utf8.count <= 256 * 1024 else { throw CSVLimit() }
                    size += value.utf8.count
                }
                guard size <= 8 * 1024 * 1024 else { throw CSVLimit() }
                let bytes = Data(Self.csvLine(row, preserve: preserveSpelling).utf8)
                guard bytes.count <= maximum - count else { throw CSVLimit() }
                try Task.checkCancellation()
                try file.write(contentsOf: bytes)
                count += bytes.count
            }
            try file.close()
        } catch {
            try? file.close()
            throw error
        }
        try Task.checkCancellation()
        try check()
        complete = true
        return count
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
