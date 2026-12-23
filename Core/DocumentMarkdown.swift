import Foundation
#if canImport(PDFKit)
import PDFKit
#endif

enum DocumentMarkdown {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    static let outputLimit = 2 * 1024 * 1024
    static let tooLarge = Failure("转换后的 Markdown 超过 2 MB，请先拆分文档。")

    struct Writer {
        private(set) var text = ""
        mutating func append(_ value: String) throws {
            try Task.checkCancellation()
            guard value.utf8.count <= outputLimit - text.utf8.count else { throw tooLarge }
            text += value
        }
    }

    static func convert(_ url: URL, title: String) throws -> String {
        try Task.checkCancellation()
        let ext = url.pathExtension.lowercased()
        let megabytes: Int
        switch ext {
        case "pdf": megabytes = 128
        case "docx": megabytes = 32
        case "txt", "md", "markdown", "json", "tsv", "csv": megabytes = 4
        default: throw Failure("请选择 PDF、DOCX、TXT、Markdown、JSON、CSV 或 TSV 文件。")
        }
        guard url.isFileURL,
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize else { throw Failure("无法读取本地文件。") }
        guard size <= megabytes * 1024 * 1024 else {
            throw Failure("此类文件最多支持 \(megabytes) MB，请先拆分文件。")
        }
        let name = title.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        var writer = Writer()
        if ext != "md" && ext != "markdown" && !name.isEmpty {
            try writer.append("# \(escape(name))\n\n")
        }
        if ext == "pdf" {
            try pdf(url, title: name, into: &writer)
        } else {
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count == size else {
                throw Failure("读取文件失败，请重新选择文件。")
            }
            if ext == "docx" {
                try OfficeText.convert(data, into: &writer)
            } else {
                let source = try decode(data)
                switch ext {
                case "md", "markdown":
                    // Preserve YAML front matter, headings and the author's existing formatting.
                    try writer.append(source)
                case "csv", "tsv":
                    let table = try parse(source, delimiter: ext == "csv" ? 44 : 9)
                    try table.write(into: &writer)
                case "json":
                    guard (try? JSONSerialization.jsonObject(with: Data(source.utf8), options: .fragmentsAllowed)) != nil else {
                        throw Failure("JSON 格式不正确，请检查引号、括号和逗号。")
                    }
                    // Keep the original keys, number precision and whitespace.
                    try writer.append("```json\n\(source)\n```\n")
                default:
                    try writer.append(escape(source))
                }
            }
        }
        try Task.checkCancellation()
        return writer.text
    }

    private static func decode(_ data: Data) throws -> String {
        let encoding: String.Encoding
        let skip: Int
        if data.starts(with: [0xFF, 0xFE]) { encoding = .utf16LittleEndian; skip = 2 }
        else if data.starts(with: [0xFE, 0xFF]) { encoding = .utf16BigEndian; skip = 2 }
        else { encoding = .utf8; skip = data.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0 }
        guard let text = String(data: data.dropFirst(skip), encoding: encoding),
              !text.utf8.contains(0) else { throw Failure("请使用 UTF-8 或带 BOM 的 UTF-16 文本文件。") }
        guard text.utf8.count <= outputLimit else { throw tooLarge }
        guard text.contains(where: { !$0.isWhitespace }) else { throw Failure("文件中没有可转换的文字。") }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    private static func pdf(_ url: URL, title: String, into writer: inout Writer) throws {
        #if canImport(PDFKit)
        let pages = try PDFProcessor.inspect(url, name: title)
        guard let document = PDFDocument(url: url), document.pageCount == pages.count else {
            throw Failure("无法重新读取 PDF。")
        }
        var hasText = false
        for item in pages {
            try Task.checkCancellation()
            guard let page = document.page(at: item.index) else { throw Failure("无法读取 PDF 第 \(item.index + 1) 页。") }
            guard page.numberOfCharacters <= outputLimit else { throw tooLarge }
            try writer.append("## 第 \(item.index + 1) 页\n\n")
            if let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                try writer.append(escape(text))
                hasText = true
            } else {
                try writer.append("（此页没有可提取的文字层。）")
            }
            try writer.append("\n\n")
        }
        guard hasText else { throw Failure("此 PDF 没有可提取的文字层。扫描件或纯图片需要先进行文字识别。") }
        #else
        throw Failure("此设备不支持 PDF 文字提取。")
        #endif
    }

    /// Escape plain content before placing it into Markdown headings, paragraphs or table cells.
    static func escape(_ text: String, cell: Bool = false) -> String {
        var result = ""
        for c in text.unicodeScalars {
            switch c {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\n" where cell: result += "<br>"
            case "\\", "*", "_", "[", "]", "#", "|", "~", "`":
                result += "\\"
                result.unicodeScalars.append(c)
            default: result.unicodeScalars.append(c)
            }
        }
        return result
    }

    struct Table {
        private var rows = [[String]]()
        private var width = 0

        mutating func add(_ row: [String]) throws {
            width = max(width, row.count)
            guard width <= 256, (rows.count + 1) * width <= 120_000 else {
                throw Failure("表格最多支持 256 列和 12 万个单元格，请先拆分。")
            }
            rows.append(row)
        }

        func write(into writer: inout Writer) throws {
            guard width > 0 else { throw Failure("表格中没有可读取的行。") }
            for (index, row) in rows.enumerated() {
                try writer.append("|")
                for i in 0..<width {
                    let value = i < row.count ? escape(row[i], cell: true) : ""
                    try writer.append(" \(value) |")
                }
                try writer.append("\n")
                if index == 0 { try writer.append("|" + String(repeating: " --- |", count: width) + "\n") }
            }
        }
    }

    /// Byte-wise parsing keeps delimiters, doubled quotes and quoted newlines unambiguous in UTF-8.
    private static func parse(_ text: String, delimiter: UInt8) throws -> Table {
        enum Field { case start, plain, quoted, closed }
        var table = Table()
        var row = [String]()
        var bytes = [UInt8]()
        var state = Field.start
        let malformed = Failure("表格的引号格式不正确。字段内的双引号请写成两个连续的双引号。")
        func finishField() throws {
            guard row.count < 256 else { throw Failure("表格超过 256 列，请先拆分。") }
            row.append(String(decoding: bytes, as: UTF8.self))
            bytes.removeAll(keepingCapacity: true)
            state = .start
        }
        func finishRow() throws {
            if row.isEmpty && state == .start { return }
            try finishField()
            try table.add(row)
            row = []
        }
        for (offset, byte) in text.utf8.enumerated() {
            if offset % 4096 == 0 { try Task.checkCancellation() }
            if state == .quoted {
                if byte == 34 { state = .closed } else { bytes.append(byte) }
            } else if byte == delimiter {
                try finishField()
            } else if byte == 10 {
                try finishRow()
            } else if byte == 34 {
                guard state == .start || state == .closed else { throw malformed }
                if state == .closed { bytes.append(byte) }
                state = .quoted
            } else {
                guard state != .closed else { throw malformed }
                state = .plain
                bytes.append(byte)
            }
        }
        guard state != .quoted else { throw malformed }
        try finishRow()
        return table
    }
}
