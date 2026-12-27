import CoreText
import PDFKit
import UIKit

/// One source at a time. Only the new page's drawing commands go into the
/// destination. In particular no material from another parity is inserted.
struct PrintLayoutRenderer {
    let document: PDFDocument
    let sources: [PrintLayout.Source]
    let settings: PrintLayoutSettings
    let monochrome: Bool
    let progress: Progress

    private func asImage(_ index: Int) -> Bool {
        // A PDF clipping path alone can leave off-crop strings and original
        // image streams recoverable. Burn the visible crop into pixels instead.
        monochrome || settings.imageOnly || sources[index].cropped
    }

    func write(_ sheets: [PrintLayout.Sheet], to url: URL) throws -> Int {
        try PDFProcessor.check(progress)
        guard let first = sheets.first else { throw DocumentIssue.invalid }
        var media = CGRect(origin: .zero, size: first.size)
        guard let pdf = CGContext(url as CFURL, mediaBox: &media, nil) else { throw DocumentIssue.write }
        defer { pdf.closePDF() }
        var imagePages = 0
        for (number, sheet) in sheets.enumerated() {
            try PDFProcessor.check(progress)
            var bounds = CGRect(origin: .zero, size: sheet.size)
            pdf.beginPage(mediaBox: &bounds)
            defer { pdf.endPage() }
            for placement in sheet.placements {
                try autoreleasepool {
                    try PDFProcessor.check(progress)
                    let index = placement.index
                    guard let ref = document.page(at: index)?.pageRef else {
                        throw PDFProcessor.Failure.missingPage(index + 1)
                    }
                    let rect = pdfRect(placement.rect, height: sheet.size.height)
                    if asImage(index) {
                        let image = try raster(ref, page: index + 1)
                        pdf.saveGState()
                        if monochrome && settings.tone == .binary { pdf.interpolationQuality = .none }
                        pdf.draw(image, in: rect)
                        pdf.restoreGState()
                        imagePages += 1
                    } else {
                        draw(ref, source: sources[index], in: rect, context: pdf)
                    }
                    if let border = placement.border {
                        pdf.saveGState()
                        pdf.setStrokeColor(gray: 0.55, alpha: 1)
                        pdf.stroke(pdfRect(border, height: sheet.size.height).insetBy(dx: 0.25, dy: 0.25), width: 0.5)
                        pdf.restoreGState()
                    }
                }
            }
            for title in sheet.titles {
                try draw(title, on: sheet.size, page: number + 1, context: pdf)
            }
            progress.completedUnitCount += 1
        }
        return imagePages
    }

    private func pdfRect(_ rect: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }

    private func draw(_ page: CGPDFPage, source: PrintLayout.Source, in rect: CGRect, context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rect)
        context.translateBy(x: rect.midX, y: rect.midY)
        context.rotate(by: -CGFloat(source.rotation) * .pi / 180)
        let scale = min(rect.width / source.size.width, rect.height / source.size.height)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -source.crop.midX, y: -source.crop.midY)
        context.clip(to: source.crop)
        context.drawPDFPage(page)
    }

    private func raster(_ page: CGPDFPage, page number: Int) throws -> CGImage {
        guard let original = PDFRaster.png.render(page) else { throw PDFProcessor.Failure.render(number) }
        guard monochrome else { return original }
        try PDFProcessor.check(progress)
        let width = original.width, height = original.height
        guard let gray = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                   space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { throw PDFProcessor.Failure.render(number) }
        gray.draw(original, in: CGRect(x: 0, y: 0, width: width, height: height))
        if settings.tone == .binary {
            guard let data = gray.data, gray.bytesPerRow == width else { throw PDFProcessor.Failure.render(number) }
            let pixels = UnsafeMutableRawBufferPointer(start: data, count: width * height)
            try PrintLayout.binarize(pixels, threshold: settings.threshold, progress: progress)
        }
        guard let image = gray.makeImage() else { throw PDFProcessor.Failure.render(number) }
        return image
    }

    private func draw(_ title: PrintLayout.Title, on size: CGSize, page: Int, context: CGContext) throws {
        let band = pdfRect(title.band, height: size.height)
        let value = NSAttributedString(string: title.text, attributes: [
            .font: UIFont.systemFont(ofSize: CGFloat(settings.fontSize)), .foregroundColor: UIColor.black
        ])
        let line = CTLineCreateWithAttributedString(value as CFAttributedString)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        guard width > 0, width <= band.width, ascent + descent <= band.height else {
            throw DocumentIssue("第 \(page) 页放不下页眉或页脚，请缩短文字或减小字号。",
                                "Header or footer does not fit page \(page). Shorten the text or reduce the font size.")
        }
        let x: CGFloat
        switch title.alignment {
        case .left: x = band.minX
        case .center: x = band.midX - width / 2
        case .right: x = band.maxX - width
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: x, y: band.midY - (ascent - descent) / 2)
        context.setTextDrawingMode(.fill)
        CGPDFContextBeginTag(context, .span, [CGPDFTagProperty.actualText: title.text] as CFDictionary)
        CTLineDraw(line, context)
        CGPDFContextEndTag(context)
    }

    func verify(_ sheets: [PrintLayout.Sheet], at url: URL) throws {
        try PDFProcessor.check(progress)
        try DocumentDisk.verify(url, pages: sheets.count)
        guard let output = PDFDocument(url: url), !output.isLocked, output.pageCount == sheets.count else {
            throw DocumentIssue.write
        }
        for (index, sheet) in sheets.enumerated() {
            try autoreleasepool {
                try PDFProcessor.check(progress)
                guard let page = output.page(at: index), let ref = page.pageRef, ref.rotationAngle == 0,
                      page.annotations.isEmpty else { throw DocumentIssue.write }
                for box in [ref.getBoxRect(.mediaBox), ref.getBoxRect(.cropBox)] {
                    guard abs(box.width - sheet.size.width) < 0.02, abs(box.height - sheet.size.height) < 0.02
                    else { throw DocumentIssue.write }
                }
                var expected = PrintLayout.TextCheck()
                for placement in sheet.placements where !asImage(placement.index) {
                    try PDFProcessor.check(progress)
                    guard let source = document.page(at: placement.index) else { throw DocumentIssue.invalid }
                    expected.include(try text(source, limit: 100_000))
                }
                for title in sheet.titles { expected.include(title.text) }
                guard try expected.matches(text(page, limit: 1_000_000)) else {
                    throw DocumentIssue("输出第 \(index + 1) 页的可选文字未通过核对。请检查原件，或选择将正文转为图像。",
                                        "Selectable text did not verify on sheet \(index + 1). Check the source or export the body as images.")
                }
            }
            progress.completedUnitCount += 1
        }
    }

    private func text(_ page: PDFPage, limit: Int) throws -> String {
        let count = page.numberOfCharacters
        guard (0...limit).contains(count) else {
            throw DocumentIssue("单页文字过多，无法安全核对。请拆分或将正文转为图像。",
                                "Too much text to verify on one page. Split the PDF or export the body as images.")
        }
        guard count != 0 else { return "" }
        guard let text = page.string, !text.isEmpty, text.utf16.count <= limit else { throw DocumentIssue.write }
        return text
    }
}
