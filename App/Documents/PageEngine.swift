import PDFKit
import UIKit

struct Mark: Codable {
    var angle = -28.0
    var opacity = 0.22
    var density = 3
    var color = 0
    var x = 0.5
    var y = 0.75
    var scale = 1.0
    /// `tile` keeps the existing diagonal repeat. Header and footer draw one line.
    var placement = PDFWatermark.Placement.tile
    /// `0` keeps the size derived from density.
    var fontSize = 0.0

    init() {}

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        angle = try box.decodeIfPresent(Double.self, forKey: .angle) ?? -28
        opacity = try box.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.22
        density = try box.decodeIfPresent(Int.self, forKey: .density) ?? 3
        color = try box.decodeIfPresent(Int.self, forKey: .color) ?? 0
        x = try box.decodeIfPresent(Double.self, forKey: .x) ?? 0.5
        y = try box.decodeIfPresent(Double.self, forKey: .y) ?? 0.75
        scale = try box.decodeIfPresent(Double.self, forKey: .scale) ?? 1
        placement = try box.decodeIfPresent(PDFWatermark.Placement.self, forKey: .placement) ?? .tile
        fontSize = try box.decodeIfPresent(Double.self, forKey: .fontSize) ?? 0
    }

    func draw(_ text: String, in rect: CGRect, context c: CGContext) {
        guard !text.isEmpty else { return }
        // NSString.draw paints into the current UIKit context. The PDF renderer
        // owns `c`, but that context is not always the current one.
        UIGraphicsPushContext(c)
        defer { UIGraphicsPopContext() }
        let colors: [UIColor] = [.darkGray, .systemBlue, .systemRed]
        let ink = colors.indices.contains(color) ? colors[color] : .darkGray
        let pointSize = PDFWatermark.fontSize(page: rect.size, density: density, requested: fontSize)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: pointSize, weight: .medium),
            .foregroundColor: ink.withAlphaComponent(opacity),
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        if placement != .tile {
            let band = PDFWatermark.band(page: rect.size, placement: placement, fontSize: pointSize)
            let origin = CGPoint(x: band.midX - size.width / 2, y: band.midY - size.height / 2)
            (text as NSString).draw(at: origin, withAttributes: attrs)
            return
        }
        let cell = min(rect.width, rect.height) / CGFloat(max(1, density))
        c.saveGState()
        c.clip(to: rect)
        c.translateBy(x: rect.midX, y: rect.midY)
        c.rotate(by: angle * .pi / 180)
        let radius = hypot(rect.width, rect.height) / 2
        guard cell.isFinite, cell > 0, radius / cell < 150 else {
            c.restoreGState()
            return
        }
        let count = Int(ceil(radius / cell))
        let factor = fontSize > 0 ? 1 : min(1, cell * 0.9 / max(size.width, 1))
        for row in -count...count {
            for col in -count...count {
                c.saveGState()
                c.translateBy(x: CGFloat(col) * cell, y: CGFloat(row) * cell)
                c.scaleBy(x: factor, y: factor)
                (text as NSString).draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2), withAttributes: attrs)
                c.restoreGState()
            }
        }
        c.restoreGState()
    }
}
enum PageEngine {
    static func dimensions(_ page: PDFPage) throws -> CGSize {
        let box = page.bounds(for: .cropBox)
        guard box.width.isFinite, box.height.isFinite, min(box.width, box.height) > 0,
            max(box.width, box.height) < 30000
        else { throw DocumentIssue.invalid }
        return page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }
    static func longImage(_ doc: PDFDocument, to url: URL, progress: Progress) throws {
        var heights = [CGFloat]()
        let width: CGFloat = 1200
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { throw DocumentIssue.invalid }
            let size = try dimensions(page)
            heights.append(ceil(width * size.height / size.width))
        }
        let height = heights.reduce(0, +)
        guard height <= 20000 else {
            throw DocumentIssue("长图超过 2400 万像素，请分段提取。", "Image exceeds 24 MP. Extract fewer pages.")
        }
        var failure: Error?
        let image = Imaging.canvas(CGSize(width: width, height: height)) { _ in
            var y: CGFloat = 0
            for (i, h) in heights.enumerated() {
                if progress.isCancelled || Task.isCancelled {
                    failure = CancellationError()
                    break
                }
                autoreleasepool {
                    guard let ref = doc.page(at: i)?.pageRef, let cg = PDFRaster.png.render(ref) else {
                        failure = DocumentIssue.invalid
                        return
                    }
                    UIImage(cgImage: cg).draw(in: CGRect(x: 0, y: y, width: width, height: h))
                    y += h
                }
                progress.completedUnitCount += 1
            }
        }
        if let failure { throw failure }
        guard let cg = image.cgImage, PDFRaster.writePNG(cg, to: url) else { throw DocumentIssue.write }
    }
    static func modify(_ doc: PDFDocument, step: DocumentStep, to url: URL, progress: Progress) throws {
        if step.tool == .crop {
            for i in 0..<doc.pageCount {
                try PDFProcessor.check(progress)
                guard let page = doc.page(at: i) else { throw DocumentIssue.invalid }
                let rect = page.bounds(for: .cropBox)
                let margins = step.crop ?? DocumentCrop(all: step.margin)
                guard let cropped = margins.bounds(in: rect, rotation: page.rotation) else {
                    throw DocumentIssue.invalid
                }
                page.setBounds(cropped, for: .cropBox)
                progress.completedUnitCount += 1
            }
            guard doc.write(to: url) else { throw DocumentIssue.write }
        } else {
            guard (0..<doc.pageCount).allSatisfy({ doc.page(at: $0)?.annotations.isEmpty == true }) else {
                throw DocumentIssue("文档含批注或表单，为避免丢失内容，请先提供扁平化副本。", "Flatten annotations and forms before marking.")
            }
            let ink = step.ink.flatMap { UIImage(data: $0) }
            guard ink != nil || !step.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DocumentIssue("请输入水印或签名。", "Enter a watermark or add a signature.")
            }
            if ink != nil && step.page > doc.pageCount { throw DocumentIssue.invalid }
            var failure: Error?
            let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
            try renderer.writePDF(to: url) { ctx in
                for i in 0..<doc.pageCount {
                    if Task.isCancelled || progress.isCancelled {
                        failure = CancellationError()
                        break
                    }
                    guard let page = doc.page(at: i), let size = try? dimensions(page), let ref = page.pageRef else {
                        failure = DocumentIssue.invalid
                        break
                    }
                    let rect = CGRect(origin: .zero, size: size)
                    ctx.beginPage(withBounds: rect, pageInfo: [:])
                    let c = ctx.cgContext
                    c.saveGState()
                    c.translateBy(x: 0, y: size.height)
                    c.scaleBy(x: 1, y: -1)
                    c.concatenate(ref.getDrawingTransform(.cropBox, rect: rect, rotate: 0, preserveAspectRatio: true))
                    c.clip(to: page.bounds(for: .cropBox))
                    c.drawPDFPage(ref)
                    c.restoreGState()
                    if let ink {
                        if step.page == i + 1 {
                            let width = min(
                                size.width * 0.28 * step.mark.scale,
                                size.height * 0.7 * ink.size.width / ink.size.height)
                            let h = width * ink.size.height / ink.size.width
                            ink.draw(
                                in: CGRect(
                                    x: (size.width - width) * step.mark.x, y: (size.height - h) * step.mark.y,
                                    width: width, height: h))
                        }
                    } else {
                        step.mark.draw(step.text, in: rect, context: c)
                    }
                    progress.completedUnitCount += 1
                }
            }
            if let failure { throw failure }
        }
        try DocumentDisk.verify(url, pages: doc.pageCount)
    }

    // Keep embedded text, form fields and annotations. Only rebuild image-only PDFs.
    static func optimize(_ source: URL, initial: URL, target: Int, progress: Progress) throws -> URL {
        guard target > 0, try initial.bytes() > target, let doc = PDFDocument(url: source) else { return initial }
        for index in 0..<doc.pageCount {
            try PDFProcessor.check(progress)
            guard let page = doc.page(at: index), page.numberOfCharacters == 0, page.annotations.isEmpty,
                page.rotation == 0, page.bounds(for: .cropBox) == page.bounds(for: .mediaBox)
            else { return initial }
        }
        var best = initial
        for (edge, quality) in [(2000, 0.76), (1560, 0.63), (1220, 0.53), (960, 0.44)] {
            try PDFProcessor.check(progress)
            let candidate = initial.deletingLastPathComponent().appending(path: "\(edge).pdf")
            var bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
            guard let context = CGContext(candidate as CFURL, mediaBox: &bounds, nil) else { throw DocumentIssue.write }
            do {
                defer { context.closePDF() }
                progress.totalUnitCount = Int64(doc.pageCount)
                progress.completedUnitCount = 0
                for i in 0..<doc.pageCount {
                    try autoreleasepool {
                        try PDFProcessor.check(progress)
                        guard let page = doc.page(at: i), let ref = page.pageRef, let cg = PDFRaster.png.render(ref)
                        else { throw DocumentIssue.invalid }
                        var box = CGRect(origin: .zero, size: try dimensions(page))
                        let scale = min(1, CGFloat(edge) / CGFloat(max(cg.width, cg.height)))
                        let sz = CGSize(
                            width: max(1, CGFloat(cg.width) * scale), height: max(1, CGFloat(cg.height) * scale))
                        let image = Imaging.canvas(sz) { _ in
                            UIImage(cgImage: cg).draw(in: CGRect(origin: .zero, size: sz))
                        }
                        guard let jpeg = image.jpegData(compressionQuality: quality),
                            let provider = CGDataProvider(data: jpeg as CFData),
                            let encoded = CGImage(
                                jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true,
                                intent: .defaultIntent)
                        else { throw DocumentIssue.write }
                        context.beginPage(mediaBox: &box)
                        context.draw(encoded, in: box)
                        context.endPage()
                        progress.completedUnitCount += 1
                    }
                }
            }
            try DocumentDisk.verify(candidate, pages: doc.pageCount)
            if try candidate.bytes() < best.bytes() { best = candidate }
            if try best.bytes() <= target { break }
        }
        return best
    }

    /// Cover matches, then flatten those pages. A black annotation would leave
    /// the original text selectable, so marked pages become images.
    static func redact(_ doc: PDFDocument, step: DocumentStep, to url: URL, progress: Progress) throws {
        let phrases = PDFRedaction.phrases(in: step.text)
        guard !phrases.isEmpty || step.redactManual else {
            throw DocumentIssue("请输入要涂黑的文字，或打开手动区域。", "Enter text to redact, or turn on the manual area.")
        }
        guard (0..<doc.pageCount).allSatisfy({ doc.page(at: $0)?.annotations.isEmpty == true }) else {
            throw DocumentIssue("文档含批注或表单，为避免丢失内容，请先提供扁平化副本。", "Flatten annotations and forms before redacting.")
        }
        var marks = Array(repeating: [CGRect](), count: doc.pageCount)
        var found = 0
        for phrase in phrases {
            for selection in doc.findString(phrase, withOptions: [.caseInsensitive]) {
                for page in selection.pages {
                    let index = doc.index(for: page)
                    guard marks.indices.contains(index) else { continue }
                    let bounds = page.bounds(for: .cropBox)
                    let box = selection.bounds(for: page)
                    // PDF selection bounds are bottom-left. Store top-left boxes.
                    let top = CGRect(x: box.minX - bounds.minX, y: bounds.maxY - box.maxY,
                                     width: box.width, height: box.height)
                    if let padded = PDFRedaction.padded(top, in: CGRect(origin: .zero, size: bounds.size)) {
                        marks[index].append(padded)
                        found += 1
                    }
                }
                guard found <= PDFRedaction.matchLimit else {
                    throw DocumentIssue("匹配超过 \(PDFRedaction.matchLimit) 处，请缩小文字范围。", "More than \(PDFRedaction.matchLimit) matches. Narrow the text.")
                }
            }
        }
        if step.redactManual {
            let pageIndex = min(max(step.page, 1), doc.pageCount) - 1
            let size = try dimensions(doc.page(at: pageIndex)!)
            if let box = PDFRedaction.manualBox(x: step.redactX, y: step.redactY, width: step.redactW,
                                                height: step.redactH, page: size) {
                marks[pageIndex].append(box)
                found += 1
            }
        }
        guard found > 0 else {
            throw DocumentIssue("没有找到要涂黑的文字。", "No matching text was found.")
        }
        let output = PDFDocument()
        progress.totalUnitCount = Int64(doc.pageCount)
        for index in 0..<doc.pageCount {
            try PDFProcessor.check(progress)
            guard let page = doc.page(at: index) else { throw DocumentIssue.invalid }
            let boxes = PDFRedaction.merged(marks[index])
            if boxes.isEmpty {
                output.insert(page, at: output.pageCount)
            } else {
                guard let ref = page.pageRef, let rendered = PDFRaster.png.render(ref) else { throw DocumentIssue.invalid }
                let size = try dimensions(page)
                let image = Imaging.canvas(size) { context in
                    UIImage(cgImage: rendered).draw(in: CGRect(origin: .zero, size: size))
                    context.setFillColor(UIColor.black.cgColor)
                    for box in boxes { context.fill(box) }
                }
                guard let cg = image.cgImage, let flat = PDFPage(image: UIImage(cgImage: cg)) else {
                    throw DocumentIssue.write
                }
                output.insert(flat, at: output.pageCount)
            }
            progress.completedUnitCount = Int64(index + 1)
        }
        guard output.write(to: url) else { throw DocumentIssue.write }
        if let written = PDFDocument(url: url) {
            for phrase in phrases where !written.findString(phrase, withOptions: [.caseInsensitive]).isEmpty {
                throw DocumentIssue("涂黑后仍能检索到原文，已停止导出。", "Redacted text is still searchable. Export stopped.")
            }
        }
    }
}
