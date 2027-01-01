import PDFKit

enum RedactionOutput {
    /// Unmarked pages can reference shared resources or contain images
    /// outside their CropBox. Never transfer a PDF object to the new file.
    static func flatten(_ source: PDFDocument, plan: RedactionPlan, marks: [[CGRect]],
                        to url: URL, progress: Progress) throws {
        var media = CGRect(origin: .zero, size: plan.layouts[0].points)
        guard let pdf = CGContext(url as CFURL, mediaBox: &media, nil) else { throw DocumentIssue.write }
        defer { pdf.closePDF() }
        for index in marks.indices {
            try PDFProcessor.check(progress)
            defer { progress.completedUnitCount += 1 }
            try autoreleasepool {
                let layout = plan.layouts[index]
                guard let page = source.page(at: index), let ref = page.pageRef, let original = PDFRaster.png.render(ref),
                      let bitmap = buffer(layout) else { throw DocumentIssue.invalid }
                bitmap.draw(original, in: layout.pixels)
                guard let data = bitmap.data else { throw DocumentIssue.write }
                let pixels = UnsafeRawBufferPointer(start: data, count: bitmap.bytesPerRow * bitmap.height)
                for box in plan.marks[index] {
                    guard PDFRedaction.hasVisibleDetail(pixels, width: bitmap.width, height: bitmap.height, box: box)
                    else {
                        throw DocumentIssue("第 \(index + 1) 页的匹配位置看不到文字，请检查原页或改用手动框选。",
                                            "No visible detail at a match on page \(index + 1). Check the page or draw a box.")
                    }
                }
                bitmap.setFillColor(gray: 0, alpha: 1)
                bitmap.setShouldAntialias(false)
                for box in marks[index] {
                    bitmap.fill(CGRect(x: box.minX, y: layout.pixels.height - box.maxY,
                                       width: box.width, height: box.height))
                }
                guard let image = bitmap.makeImage() else { throw DocumentIssue.write }
                var box = CGRect(origin: .zero, size: layout.points)
                var lines = [PDFPageText.Line]()
                if marks[index].isEmpty, page.numberOfCharacters > 0 {
                    if plan.hits.isEmpty, let words = try plainLines(page, layout: layout) {
                        lines = words
                    } else {
                        // In keyword mode, rebuild search text strictly from
                        // visible pixels. Never reuse hidden or off-page text.
                        lines = try PDFPageText.recognize(image)
                        try PDFProcessor.check(progress)
                        let keywords = PDFRedaction.KeywordCheck(plan.hits.map(\.phrase))
                        guard keywords.permits(lines.map(\.text).joined(), allowEmpty: false) else {
                            throw DocumentIssue("第 \(index + 1) 页未通过可见文字复核，已停止导出。",
                                                "Visible text verification failed on page \(index + 1). Export stopped.")
                        }
                    }
                }
                pdf.beginPage(mediaBox: &box)
                pdf.draw(image, in: box)
                if !lines.isEmpty {
                    PDFSearch.drawLayer(lines, in: pdf, crop: box, raster: box, degrees: 0, progress: progress)
                }
                pdf.endPage()
            }
        }
    }

    /// A manual box applies to one page. Retain exact words on other
    /// plain pages only when all lines are inside the visible paper.
    private static func plainLines(_ page: PDFPage, layout: PDFRedaction.Layout) throws -> [PDFPageText.Line]? {
        guard try PDFTextVisibility.mayIndex(page), layout.rotation == 0,
              let selection = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)) else { return nil }
        var result = [PDFPageText.Line]()
        for line in selection.selectionsByLine() {
            try Task.checkCancellation()
            guard let text = line.string, !text.isEmpty else { continue }
            let bounds = line.bounds(for: page)
            guard layout.crop.contains(bounds), let box = layout.displayBox(bounds) else { return nil }
            let normalized = CGRect(x: box.minX / layout.points.width, y: 1 - box.maxY / layout.points.height,
                                    width: box.width / layout.points.width, height: box.height / layout.points.height)
            result.append(.init(text: text, bounds: normalized))
        }
        return result.isEmpty ? nil : result
    }

    private static func buffer(_ layout: PDFRedaction.Layout) -> CGContext? {
        let width = Int(layout.pixels.width)
        return CGContext(data: nil, width: width, height: Int(layout.pixels.height),
                         bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                         bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue)
    }

    static func verify(_ url: URL, source: PDFDocument, plan: RedactionPlan, marks: [[CGRect]],
                       progress: Progress) throws {
        try DocumentDisk.verify(url, pages: source.pageCount)
        guard let output = PDFDocument(url: url), !output.isLocked, output.pageCount == source.pageCount,
              output.pageCount == marks.count else { throw DocumentIssue.write }
        let keywords = PDFRedaction.KeywordCheck(plan.hits.map(\.phrase))
        for hit in plan.hits {
            try PDFProcessor.check(progress)
            guard output.findString(hit.phrase, fromSelection: nil, withOptions: [.caseInsensitive]) == nil else {
                throw DocumentIssue("涂黑后仍能检索到原文，已停止导出。", "Redacted text is still searchable. Export stopped.")
            }
        }
        for index in marks.indices {
            try PDFProcessor.check(progress)
            try autoreleasepool {
                let layout = plan.layouts[index]
                guard let ref = source.page(at: index)?.pageRef, let page = output.page(at: index),
                      let written = page.pageRef, page.annotations.isEmpty,
                      let actual = PDFRedaction.Layout(media: written.getBoxRect(.mediaBox),
                                                       crop: written.getBoxRect(.cropBox),
                                                       rotation: Int(written.rotationAngle)),
                      abs(actual.points.width - layout.points.width) < 0.01,
                      abs(actual.points.height - layout.points.height) < 0.01,
                      let original = PDFRaster.png.render(ref), let before = buffer(layout), let after = buffer(layout)
                else { throw DocumentIssue.write }
                before.draw(original, in: layout.pixels)
                // A second crop/centering pass could shift fractional pages.
                guard actual.rotation == 0, marks[index].isEmpty || page.numberOfCharacters == 0,
                      written.getBoxRect(.cropBox) == written.getBoxRect(.mediaBox) else { throw DocumentIssue.write }
                after.setFillColor(gray: 1, alpha: 1)
                after.fill(layout.pixels)
                after.scaleBy(x: layout.pixels.width / actual.points.width,
                              y: layout.pixels.height / actual.points.height)
                after.translateBy(x: -actual.crop.minX, y: -actual.crop.minY)
                after.interpolationQuality = .none
                after.drawPDFPage(written)
                // Even an untouched page with a selectable running header
                // can have the same term inside a scanned invoice. Check
                // every saved page, before sharing or passing to another step.
                if keywords.needed {
                    try PDFProcessor.check(progress)
                    if !keywords.permits(page.string ?? "", allowEmpty: !marks[index].isEmpty) {
                        throw DocumentIssue("第 \(index + 1) 页的文字层未通过核对，已停止导出。",
                                            "Text layer verification failed on page \(index + 1). Export stopped.")
                    }
                    guard let image = after.makeImage() else { throw DocumentIssue.write }
                    let lines = try PDFPageText.recognize(image)
                    try PDFProcessor.check(progress)
                    if marks[index].isEmpty && lines.isEmpty {
                        throw DocumentIssue("第 \(index + 1) 页未能识别可见文字。无法复核，请检查后改用手动框选。",
                                            "No visible text could be verified on page \(index + 1). Inspect and redact manually.")
                    }
                    if !keywords.permits(lines.map(\.text).joined(), allowEmpty: !marks[index].isEmpty) {
                        throw DocumentIssue("第 \(index + 1) 页图像中仍识别到关键词，已停止导出。",
                                            "A redaction term remains visible on page \(index + 1). Export stopped.")
                    }
                }
                guard let a = before.data, let b = after.data,
                      PDFRedaction.verifiedPixels(
                        before: UnsafeRawBufferPointer(start: a, count: before.bytesPerRow * before.height),
                        after: UnsafeRawBufferPointer(start: b, count: after.bytesPerRow * after.height),
                        width: before.width, height: before.height, marks: marks[index]) else {
                    throw DocumentIssue("第 \(index + 1) 页的遮盖或保留区域未通过核对，已停止导出。",
                                        "Page \(index + 1) failed the mask or retained content check. Export stopped.")
                }
            }
            progress.completedUnitCount += 1
        }
    }
}
