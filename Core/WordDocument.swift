import Foundation

/// WordprocessingML for two explicit exports. Text pages remain editable. Layout pages
/// embed one JPEG at a time and retain their orientation without holding all rasters.
enum WordDocument {
    private static let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let rels = "http://schemas.openxmlformats.org/package/2006/relationships"
    private static let word = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    private static let drawing = "http://schemas.openxmlformats.org/drawingml/2006"
    private static let xmlLimit = 8 * 1024 * 1024
    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
    private static let large = Failure("正文过长，请分段提取页面后再转 Word。")
    private static let invalid = Failure("无法写出完整 Word 文档，请检查所选页面和可用空间。")

    struct Writer {
        fileprivate var archive: OfficeArchive
        fileprivate var text = ""
        fileprivate var hasText = false
        fileprivate var sizes: [CGSize] = []
        fileprivate var count = 0

        mutating func append(text input: String) throws {
            try Task.checkCancellation()
            guard sizes.isEmpty, input.utf8.count <= xmlLimit else { throw large }
            let lines = input.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
            guard lines.count < 60_000 else { throw large }
            for (i, line) in lines.enumerated() {
                if i % 128 == 0 { try Task.checkCancellation() }
                let pageBreak = count > 0 && i == 0 ? "<w:pageBreakBefore/>" : ""
                text += """
                    <w:p><w:pPr>\(pageBreak)<w:spacing w:before="0" w:after="0" w:line="264" w:lineRule="auto"/></w:pPr><w:r><w:rPr><w:sz w:val="24"/></w:rPr><w:t xml:space="preserve">
                    """
                for scalar in line.unicodeScalars {
                    switch scalar {
                    case "\t": text += #"</w:t><w:tab/><w:t xml:space="preserve">"#
                    case "&": text += "&amp;"
                    case "<": text += "&lt;"
                    case ">": text += "&gt;"
                    default:
                        guard scalar.value >= 32, scalar.value != 0xfffe, scalar.value != 0xffff else { continue }
                        text.unicodeScalars.append(scalar)
                    }
                    if !scalar.properties.isWhitespace { hasText = true }
                    guard text.utf8.count <= xmlLimit else { throw large }
                }
                text += "</w:t></w:r></w:p>"
                guard text.utf8.count <= xmlLimit else { throw large }
            }
            count += 1
        }

        mutating func append(jpeg: Data, points: CGSize) throws {
            try Task.checkCancellation()
            guard text.isEmpty, jpeg.starts(with: [0xff, 0xd8]), jpeg.suffix(2).elementsEqual([0xff, 0xd9]),
                points.width.isFinite, points.height.isFinite, min(points.width, points.height) > 0,
                max(points.width, points.height) < 30000
            else { throw invalid }
            try archive.add("word/media/page\(count+1).jpg", jpeg)
            sizes.append(points)
            count += 1
        }

        /// Sections allow mixed portrait and landscape PDFs. Word limits paper size
        /// to 22 inches. Reserve a small amount of space below the inline image.
        private func imageBody() -> String {
            var body = ""
            for (index, size) in sizes.enumerated() {
                let number = index + 1
                let scale = min(1, 1580 / max(size.width, size.height))
                let w = max(1440, Int((size.width * scale * 20).rounded()))
                let h = max(1440, Int((size.height * scale * 20).rounded()))
                let fit = min(CGFloat(w - 20) / size.width, CGFloat(h - 140) / size.height)
                let cx = max(1, Int(size.width * fit * 635))
                let cy = max(1, Int(size.height * fit * 635))
                let orientation = w > h ? "landscape" : "portrait"
                let section = """
                    <w:sectPr><w:pgSz w:w="\(w)" w:h="\(h)" w:orient="\(orientation)"/>
                    <w:pgMar w:top="0" w:right="0" w:bottom="0" w:left="0" w:header="0" w:footer="0" w:gutter="0"/>
                    <w:vAlign w:val="center"/></w:sectPr>
                    """
                let last = number == sizes.count
                body += """
                    <w:p><w:pPr><w:spacing w:before="0" w:after="0"/><w:jc w:val="center"/>
                    <w:rPr><w:sz w:val="2"/></w:rPr>\(last ? "" : section)</w:pPr>
                    <w:r><w:rPr><w:sz w:val="2"/></w:rPr><w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0">
                    <wp:extent cx="\(cx)" cy="\(cy)"/><wp:docPr id="\(number)" name="Page \(number)" descr="PDF 第 \(number) 页"/>
                    <a:graphic><a:graphicData uri="\(drawing)/picture"><pic:pic>
                    <pic:nvPicPr><pic:cNvPr id="\(number)" name="page\(number).jpg"/><pic:cNvPicPr/></pic:nvPicPr>
                    <pic:blipFill><a:blip r:embed="rId\(number)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>
                    <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="\(cx)" cy="\(cy)"/></a:xfrm>
                    <a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic>
                    </a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>
                    """
                if last { body += section }
            }
            return body
        }

        fileprivate mutating func finish() throws -> Data {
            guard count > 0 else { throw invalid }
            guard hasText || !sizes.isEmpty else {
                throw Failure("所选页面没有可识别的正文。可改选「整页图片」保留可见内容。")
            }
            let body =
                sizes.isEmpty
                ? text + """
                    <w:sectPr><w:pgSz w:w="12240" w:h="15840"/>
                    <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720" w:gutter="0"/></w:sectPr>
                    """ : imageBody()
            let xml = """
                <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
                <w:document xmlns:w="\(word)" xmlns:r="\(office)" xmlns:wp="\(drawing)/wordprocessingDrawing" xmlns:a="\(drawing)/main" xmlns:pic="\(drawing)/picture"><w:body>
                \(body)</w:body></w:document>
                """
            guard xml.utf8.count <= xmlLimit else { throw large }
            try archive.add(
                "[Content_Types].xml",
                """
                <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
                <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
                <Default Extension="xml" ContentType="application/xml"/>
                <Default Extension="jpg" ContentType="image/jpeg"/>
                <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
                </Types>
                """)
            try archive.add(
                "_rels/.rels",
                """
                <Relationships xmlns="\(rels)"><Relationship Id="rId1" Type="\(office)/officeDocument" Target="word/document.xml"/></Relationships>
                """)
            if !sizes.isEmpty {
                var links = "<Relationships xmlns=\"\(rels)\">"
                for number in 1...count {
                    links += """
                        <Relationship Id="rId\(number)" Type="\(office)/image" Target="media/page\(number).jpg"/>
                        """
                }
                try archive.add("word/_rels/document.xml.rels", links + "</Relationships>")
            }
            let data = Data(xml.utf8)
            try archive.add("word/document.xml", data)
            try archive.finish()
            return data
        }
    }

    static func write(to url: URL, build: (inout Writer) throws -> Void) throws {
        try Task.checkCancellation()
        guard url.isFileURL, !FileManager.default.fileExists(atPath: url.path) else { throw invalid }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try Data().write(to: tmp, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let handle = try FileHandle(forWritingTo: tmp)
        var writer = Writer(archive: OfficeArchive(file: handle))
        let expected: Data
        do {
            try build(&writer)
            expected = try writer.finish()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }
        try Task.checkCancellation()
        let bytes = try Data(contentsOf: tmp, options: .alwaysMapped)
        guard try OfficeText.archiveMember(bytes, name: "word/document.xml") == expected else { throw invalid }
        try FileManager.default.moveItem(at: tmp, to: url)
    }
}
