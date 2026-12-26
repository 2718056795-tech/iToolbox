import Foundation

/// Write an offline Office Open XML workbook. Never emit formulas, hyperlinks
/// or external relationships, including when a cell starts with "=".
enum ExcelWorkbook {
    private static let spreadsheet = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let relations = "http://schemas.openxmlformats.org/package/2006/relationships"
    private static let content = "application/vnd.openxmlformats-officedocument.spreadsheetml"
    private static let tooLarge = Failure("工作簿过大，请分批选择表格或逐张导出 CSV。")

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    /// Only publish a complete workbook. Each sheet is written before rendering
    /// the next one, so a multi-page PDF never needs a whole second copy in RAM.
    static func write(_ tables: [ExtractedTable], into directory: URL) throws -> URL {
        try Task.checkCancellation()
        guard let first = tables.first else { throw Failure("没有可以导出的表格。") }
        guard tables.count <= 4090 else { throw tooLarge }
        let name = tables.count == 1 ? "第\(first.page)页-表\(first.number)" : "提取表格-\(tables.count)张"
        let url = directory.appendingPathComponent(name + ".xlsx")
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw Failure("已存在同名工作簿。请另选文件夹或更换名称。")
        }
        let pending = directory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: pending, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: pending) }
        let file = try FileHandle(forWritingTo: pending)
        do {
            var zip = Archive(file: file)
            try zip.add("_rels/.rels", """
            <Relationships xmlns="\(relations)"><Relationship Id="rId1" Type="\(office)/officeDocument" Target="xl/workbook.xml"/></Relationships>
            """)
            try zip.add("xl/styles.xml", styles)
            var types = """
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
            <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
            <Default Extension="xml" ContentType="application/xml"/>
            <Override PartName="/xl/workbook.xml" ContentType="\(content).sheet.main+xml"/>
            <Override PartName="/xl/styles.xml" ContentType="\(content).styles+xml"/>
            """
            var links = """
            <Relationships xmlns="\(relations)"><Relationship Id="style" Type="\(office)/styles" Target="styles.xml"/>
            """
            var book = """
            <workbook xmlns="\(spreadsheet)" xmlns:r="\(office)"><sheets>
            """
            var titles = Set<String>()
            for (offset, table) in tables.enumerated() {
                try Task.checkCancellation()
                let index = offset + 1
                let path = "worksheets/sheet\(index).xml"
                let proposed = "第\(table.page)页-表\(table.number)"
                let title = proposed.count <= 31 && titles.insert(proposed).inserted ? proposed : "工作表\(index)"
                book += "<sheet name=\"\(title)\" sheetId=\"\(index)\" r:id=\"rId\(index)\"/>"
                links += "<Relationship Id=\"rId\(index)\" Type=\"\(office)/worksheet\" Target=\"\(path)\"/>"
                types += "<Override PartName=\"/xl/\(path)\" ContentType=\"\(content).worksheet+xml\"/>"
                try zip.add("xl/" + path, try worksheet(table))
            }
            try zip.add("xl/workbook.xml", book + "</sheets></workbook>")
            try zip.add("xl/_rels/workbook.xml.rels", links + "</Relationships>")
            try zip.add("[Content_Types].xml", types + "</Types>")
            try zip.finish()
            try file.close()
        } catch {
            try? file.close()
            throw error
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: pending, to: url)
        return url
    }

    /// Preserve the original decimal precision when the workbook is opened.
    private static let styles: String = {
        var formats = ""
        var cells = "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>"
        for places in 1...14 {
            let format = "0." + String(repeating: "0", count: places)
            formats += "<numFmt numFmtId=\"\(163 + places)\" formatCode=\"\(format)\"/>"
            cells += "<xf numFmtId=\"\(163 + places)\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyNumberFormat=\"1\"/>"
        }
        return """
        <styleSheet xmlns="\(spreadsheet)">
        <numFmts count="14">\(formats)</numFmts>
        <fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>
        <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>
        <borders count="1"><border/></borders>
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
        <cellXfs count="15">\(cells)</cellXfs>
        <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
        </styleSheet>
        """
    }()

    private static func column(_ index: Int) -> String {
        var n = index + 1
        var result = ""
        while n > 0 {
            n -= 1
            result = String(UnicodeScalar(UInt8(65 + n % 26))) + result
            n /= 26
        }
        return result
    }

    private static func worksheet(_ table: ExtractedTable) throws -> String {
        let width = table.width
        guard (1...64).contains(width), (1...500).contains(table.rows.count),
              table.rows.allSatisfy({ $0.count == width }) else { throw tooLarge }
        let columns = (0..<width).map(column)
        var widths = Array(repeating: 12, count: width)
        var data = ""
        for (r, row) in table.rows.enumerated() {
            try Task.checkCancellation()
            data += "<row r=\"\(r + 1)\">"
            for (c, value) in row.enumerated() where !value.isEmpty {
                let ref = columns[c] + String(r + 1)
                guard value.utf16.count <= 32_767 else {
                    throw Failure("\(table.title) 的 \(ref) 超过 Excel 的字符上限，请缩短内容或改用 CSV。")
                }
                let length = value.unicodeScalars.prefix(40).reduce(0) { $0 + ($1.isASCII ? 1 : 2) }
                widths[c] = max(widths[c], min(42, length + 2))
                if let places = numberStyle(value) {
                    data += "<c r=\"\(ref)\" s=\"\(places)\" t=\"n\"><v>\(value)</v></c>"
                } else {
                    data += "<c r=\"\(ref)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escaped(value))</t></is></c>"
                }
                guard data.utf8.count <= 16 * 1024 * 1024 else { throw tooLarge }
            }
            data += "</row>"
        }
        var cols = ""
        for (c, size) in widths.enumerated() {
            cols += "<col min=\"\(c + 1)\" max=\"\(c + 1)\" width=\"\(size)\" customWidth=\"1\"/>"
        }
        var spans = [String]()
        for cell in table.merged {
            let r = cell.rows, c = cell.columns
            guard r.lowerBound >= 0, c.lowerBound >= 0, r.upperBound < table.rows.count, c.upperBound < width,
                  r.allSatisfy({ i in c.allSatisfy { j in (i == r.lowerBound && j == c.lowerBound) || table.rows[i][j].isEmpty } }) else { continue }
            spans.append("<mergeCell ref=\"\(columns[c.lowerBound])\(r.lowerBound+1):\(columns[c.upperBound])\(r.upperBound+1)\"/>")
        }
        let merges = spans.isEmpty ? "" : "<mergeCells count=\"\(spans.count)\">\(spans.joined())</mergeCells>"
        return """
        <worksheet xmlns="\(spreadsheet)">
        <sheetPr><tabColor rgb="FF29966F"/></sheetPr>
        <dimension ref="A1:\(columns[width-1])\(table.rows.count)"/>
        <cols>\(cols)</cols><sheetData>\(data)</sheetData>\(merges)</worksheet>
        """
    }

    /// Excel rounds numbers beyond 15 digits. Keep identifiers, leading zeros,
    /// dates, phone prefixes and unusual notation as text rather than guessing.
    private static func numberStyle(_ value: String) -> Int? {
        guard value.utf8.count <= 17 else { return nil }
        let bytes = value.utf8.dropFirst(value.utf8.first == 45 ? 1 : 0)
        let parts = bytes.split(separator: 46, omittingEmptySubsequences: false)
        guard let whole = parts.first, parts.count <= 2,
              whole.count == 1 || whole.first != 48,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { (48...57).contains($0) } }) else { return nil }
        let places = parts.count == 2 ? parts[1].count : 0
        return whole.count + places <= 15 ? places : nil
    }

    private static func escaped(_ input: String) -> String {
        // Protect literal OOXML escape sequences before encoding control bytes.
        let value = input.contains("_") ? input.replacingOccurrences(
            of: "_(?=[xX][a-fA-F0-9]{4}_)", with: "_x005F_", options: .regularExpression
        ) : input
        var text = ""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "&": text += "&amp;"
            case "<": text += "&lt;"
            case ">": text += "&gt;"
            case "\r": text += "&#13;"
            case "\n", "\t": text.unicodeScalars.append(scalar)
            default:
                if scalar.value < 32 || scalar.value == 0xfffe || scalar.value == 0xffff {
                    text += String(format: "_x%04X_", scalar.value)
                } else {
                    text.unicodeScalars.append(scalar)
                }
            }
        }
        return text
    }

    /// A single-disk, stored ZIP. Only the fixed ASCII package part names
    /// above reach this writer. No user text is used for archive paths.
    private struct Archive {
        let file: FileHandle
        var central = Data()
        var count: UInt16 = 0
        var offset: UInt32 = 0

        static let crcTable: [UInt32] = (0..<256).map {
            var entry = UInt32($0)
            for _ in 0..<8 { entry = (entry >> 1) ^ (entry & 1 == 0 ? 0 : 0xedb88320) }
            return entry
        }

        mutating func add(_ name: String, _ xml: String) throws {
            let path = Data(name.utf8)
            let body = Data(xml.utf8)
            guard Int(offset) + body.count + path.count + 30 <= 256 * 1024 * 1024 else { throw tooLarge }
            var crc = UInt32.max
            for (index, byte) in body.enumerated() {
                if index % 16_384 == 0 { try Task.checkCancellation() }
                crc = (crc >> 8) ^ Self.crcTable[Int((crc ^ UInt32(byte)) & 0xff)]
            }
            let size = UInt32(body.count)
            var common = Data()
            common.words(20, 0, 0, 0, 33) // version, flags, method, DOS time, 1980-01-01
            common.dwords(~crc, size, size)
            common.words(UInt16(path.count), 0)
            var header = Data()
            header.dwords(0x04034b50)
            header.append(common)
            header.append(path)
            try file.write(contentsOf: header)
            try file.write(contentsOf: body)
            central.dwords(0x02014b50)
            central.words(20)
            central.append(common)
            central.words(0, 0, 0)
            central.dwords(0, offset)
            central.append(path)
            count += 1
            offset += UInt32(header.count) + size
        }

        func finish() throws {
            var trailer = Data()
            trailer.dwords(0x06054b50)
            trailer.words(0, 0, count, count)
            trailer.dwords(UInt32(central.count), offset)
            trailer.words(0)
            try file.write(contentsOf: central)
            try file.write(contentsOf: trailer)
        }
    }
}

private extension Data {
    mutating func words(_ values: UInt16...) {
        for value in values {
            append(UInt8(truncatingIfNeeded: value))
            append(UInt8(value >> 8))
        }
    }

    mutating func dwords(_ values: UInt32...) {
        for value in values { words(UInt16(truncatingIfNeeded: value), UInt16(value >> 16)) }
    }
}
