import CoreText
import Foundation
import UIKit

/// The same private folder lifetime as TXT/Markdown. Build, close, re-open
/// every page, then publish with a move that cannot replace an earlier file.
enum NotePDFExport {
    static func write(_ draft: String, title: String, source: Bool, in folder: URL,
                      progress: Progress) async throws -> URL {
        try PDFProcessor.check(progress)
        guard folder.isFileURL else { throw DocumentIssue.write }
        let output = folder.appendingPathComponent(NoteExportFile.pdfFilename(title))
        guard !FileManager.default.fileExists(atPath: output.path) else {
            throw DocumentMarkdown.Failure("已存在同名文件，原件已保留。")
        }
        let lines = try NotePrintLayout.lines(draft, source: source, progress: progress)
        try PDFProcessor.check(progress)
        let temporary = folder.appendingPathComponent(UUID().uuidString + ".pdf")
        do {
            try Data().write(to: temporary, options: [.withoutOverwriting, .completeFileProtection])
            defer { try? FileManager.default.removeItem(at: temporary) }
            let pages = try autoreleasepool { try draw(lines, to: temporary, progress: progress) }
            try PDFProcessor.check(progress)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: temporary.path)
            try DocumentDisk.verify(temporary, pages: pages)
            try PDFProcessor.check(progress)
            try FileManager.default.moveItem(at: temporary, to: output)
            progress.completedUnitCount = progress.totalUnitCount
            return output
        } catch is CancellationError {
            throw CancellationError()
        } catch let problem as DocumentMarkdown.Failure {
            throw problem
        } catch {
            try PDFProcessor.check(progress)
            throw DocumentIssue.write
        }
    }

    private static func attributes(_ style: NotePrintLayout.Style) -> [NSAttributedString.Key: Any] {
        let font: UIFont
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.paragraphSpacing = 4
        paragraph.lineBreakMode = .byWordWrapping
        switch style {
        case .heading(let depth):
            font = .systemFont(ofSize: depth == 1 ? 20 : depth == 2 ? 16 : 14, weight: .semibold)
            paragraph.paragraphSpacingBefore = 9
            paragraph.paragraphSpacing = 7
        case .code:
            font = .monospacedSystemFont(ofSize: 10, weight: .regular)
            paragraph.lineBreakMode = .byCharWrapping
            paragraph.paragraphSpacing = 1
        case .quote, .list:
            font = .systemFont(ofSize: 12)
            if style == .quote { paragraph.firstLineHeadIndent = 14 }
            paragraph.headIndent = 14
        case .blank:
            font = .systemFont(ofSize: 6)
            paragraph.paragraphSpacing = 0
        case .body:
            font = .systemFont(ofSize: 12)
        }
        return [.font: font, .paragraphStyle: paragraph,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): UIColor.black.cgColor]
    }

    private static func attributedText(_ lines: [NotePrintLayout.Line], progress: Progress) throws -> NSAttributedString {
        let text = NSMutableAttributedString(string: "")
        var styles = [NotePrintLayout.Style: [NSAttributedString.Key: Any]]()
        text.beginEditing()
        defer { text.endEditing() }
        for (index, line) in lines.enumerated() {
            if index.isMultiple(of: 64) { try PDFProcessor.check(progress) }
            let suffix = index == lines.count - 1 ? "" : "\n"
            if styles[line.style] == nil { styles[line.style] = attributes(line.style) }
            text.append(NSAttributedString(string: line.text + suffix, attributes: styles[line.style]))
        }
        return text
    }

    private static func draw(_ lines: [NotePrintLayout.Line], to url: URL, progress: Progress) throws -> Int {
        let text = try attributedText(lines, progress: progress)
        try PDFProcessor.check(progress)
        var page = CGRect(origin: .zero, size: PrintLayoutSettings.Paper.a4.portrait)
        let frame = CGPath(rect: page.insetBy(dx: 46, dy: 54), transform: nil)
        guard let pdf = CGContext(url as CFURL, mediaBox: &page, nil) else { throw DocumentIssue.write }
        defer { pdf.closePDF() }
        try PDFProcessor.check(progress)
        let setter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        // Core Text ranges and NSAttributedString.length both use UTF-16.
        var offset = 0, count = 0
        progress.totalUnitCount = Int64(text.length + 1)
        progress.completedUnitCount = 0
        while offset < text.length {
            try PDFProcessor.check(progress)
            guard count < PDFBook.limit else {
                throw DocumentMarkdown.Failure("排版后超过 \(PDFBook.limit) 页，请分段导出。")
            }
            let next = try autoreleasepool { () throws -> Int in
                let block = CTFramesetterCreateFrame(setter, CFRange(location: offset, length: 0), frame, nil)
                try PDFProcessor.check(progress)
                let visible = CTFrameGetVisibleStringRange(block)
                guard visible.location == offset, visible.length > 0, visible.length <= text.length - offset
                else { throw DocumentIssue.write }
                pdf.beginPage(mediaBox: &page)
                defer { pdf.endPage() }
                // A PDF context already has Core Text's lower-left origin.
                // CTFrameDraw may change the graphics state used by the footer.
                pdf.textMatrix = .identity
                pdf.setFillColor(UIColor.black.cgColor)
                pdf.setTextDrawingMode(.fill)
                pdf.saveGState()
                CTFrameDraw(block, pdf)
                pdf.restoreGState()
                try PDFProcessor.check(progress)
                let label = NSAttributedString(string: String(count + 1), attributes: [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)
                ])
                let footer = CTLineCreateWithAttributedString(label as CFAttributedString)
                let width = CGFloat(CTLineGetTypographicBounds(footer, nil, nil, nil))
                pdf.textMatrix = .identity
                pdf.textPosition = CGPoint(x: page.midX - width / 2, y: 28)
                CTLineDraw(footer, pdf)
                return offset + visible.length
            }
            offset = next
            count += 1
            progress.completedUnitCount = Int64(offset)
        }
        try PDFProcessor.check(progress)
        return count
    }
}
