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
    static func longPlan(_ doc: PDFDocument, split: Bool, progress: Progress) throws -> LongImagePlan {
        var sizes = [CGSize]()
        for i in 0..<doc.pageCount {
            try PDFProcessor.check(progress)
            guard let page = doc.page(at: i) else { throw DocumentIssue.invalid }
            try PDFWordVisibility.checkOverlays(page, index: i)
            guard let ref = page.pageRef,
                  let layout = PDFRaster.png.layout(mediaBox: ref.getBoxRect(.mediaBox), cropBox: ref.getBoxRect(.cropBox),
                                                     sourceRotation: Int(ref.rotationAngle), rotation: 0)
            else { throw PDFProcessor.Failure.render(i + 1) }
            let crop = layout.crop.size
            sizes.append(ref.rotationAngle % 180 == 0 ? crop : CGSize(width: crop.height, height: crop.width))
        }
        do { return try LongImagePlan(sizes, split: split) }
        catch LongImagePlan.Issue.oversizedPage(let i) {
            throw DocumentIssue("第 \(i + 1) 页过长，请改为逐页输出 PNG 或 JPG。",
                                "Page \(i + 1) is too tall. Export individual PNG or JPG images.")
        } catch LongImagePlan.Issue.splitRequired {
            throw DocumentIssue("长图超过 2400 万像素，请开启「过长时自动分段」或减少页数。",
                                "The long image exceeds 24 MP. Enable automatic splitting or select fewer pages.")
        }
    }

    static func longImage(_ doc: PDFDocument, plan: LongImagePlan, part: LongImagePlan.Part,
                          to url: URL, progress: Progress) throws {
        try PDFProcessor.check(progress)
        guard plan.heights.count == doc.pageCount, !part.indices.isEmpty,
              part.indices.lowerBound >= 0, part.indices.upperBound <= plan.heights.count,
              (1...LongImagePlan.limit).contains(part.height),
              plan.heights[part.indices].reduce(0, +) == part.height else { throw DocumentIssue.invalid }
        let width = CGFloat(LongImagePlan.width)
        var failure: Error?
        let image = Imaging.canvas(CGSize(width: width, height: CGFloat(part.height))) { _ in
            var y: CGFloat = 0
            for index in part.indices {
                if progress.isCancelled || Task.isCancelled {
                    failure = CancellationError()
                    break
                }
                autoreleasepool {
                    guard let ref = doc.page(at: index)?.pageRef, let cg = PDFRaster.png.render(ref) else {
                        failure = PDFProcessor.Failure.render(index + 1)
                        return
                    }
                    let height = CGFloat(plan.heights[index])
                    UIImage(cgImage: cg).draw(in: CGRect(x: 0, y: y, width: width, height: height))
                    y += height
                }
                if failure != nil { break }
                progress.completedUnitCount += 1
            }
        }
        if let failure { throw failure }
        try PDFProcessor.check(progress)
        guard let cg = image.cgImage, cg.width == LongImagePlan.width, cg.height == part.height,
              PDFRaster.writePNG(cg, to: url) else { throw DocumentIssue.write }
        try PDFProcessor.check(progress)
    }

    static func modify(_ doc: PDFDocument, step: DocumentStep, to url: URL, progress: Progress) throws {
        // Validate every original page before changing even the first crop box.
        for i in 0..<doc.pageCount {
            try PDFProcessor.check(progress)
            guard let page = doc.page(at: i) else { throw DocumentIssue.invalid }
            try PDFWordVisibility.checkOverlays(page, index: i)
            if step.tool != .crop && !page.annotations.isEmpty {
                throw DocumentIssue("文档含批注或表单，为避免丢失内容，请先提供扁平化副本。", "Flatten annotations and forms before marking.")
            }
        }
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

    /// Publish one verified copy per input. Only the chosen candidate leaves
    /// the private working folder, including on errors in a later batch item.
    static func compress(_ sources: [URL], target: Int, in folder: URL, progress: Progress) throws -> DocumentProduct {
        guard !sources.isEmpty, target >= 0 else { throw DocumentIssue.invalid }
        var before = 0, after = 0
        var measured = [DocumentProduct.CompressionFile]()
        var reserved = Set<String>()
        progress.totalUnitCount = Int64(sources.count)
        progress.completedUnitCount = 0
        let files = try PhotoEngine.stagedOutputs(in: folder, progress: progress) { stage in
            try sources.map { source in
                try autoreleasepool {
                    try PDFProcessor.check(progress)
                    let pages = try autoreleasepool { try PDFProcessor.inspect(source, name: source.lastPathComponent) }
                    let size = try source.bytes()
                    let child = Progress(totalUnitCount: 2)
                    progress.addChild(child, withPendingUnitCount: 1)
                    let ext = source.isPDF ? source.pathExtension : "pdf"
                    let copy = try DocumentDisk.available(stage, source.stem, ext, excluding: reserved, generated: true)
                    reserved.insert(copy.lastPathComponent.lowercased())
                    if size <= target {
                        // Already within budget. Keep every byte of the approved original.
                        try DocumentDisk.fm.copyItem(at: source, to: copy)
                    } else {
                        let part = try DocumentDisk.directory(stage.appending(path: UUID().uuidString))
                        defer { DocumentDisk.clean(part) }
                        let rewrite = Progress(totalUnitCount: 1)
                        child.addChild(rewrite, withPendingUnitCount: 1)
                        // Release PDFKit's rewrite and verification documents
                        // before allocating a bitmap for any scan candidates.
                        let initial = try autoreleasepool {
                            try PDFProcessor.export(pages, as: .compressed, to: part,
                                                    progress: rewrite, compressionTarget: target)
                        }
                        guard let first = initial.first else { throw DocumentIssue.write }
                        try PDFProcessor.check(progress)
                        let render = Progress(totalUnitCount: 1)
                        child.addChild(render, withPendingUnitCount: 1)
                        let best = try optimize(source, initial: first, target: target, progress: render)
                        try DocumentDisk.fm.moveItem(at: best, to: copy)
                        render.completedUnitCount = render.totalUnitCount
                    }
                    try PDFProcessor.check(progress)
                    try DocumentDisk.verify(copy, pages: pages.count)
                    let bytes = try copy.bytes()
                    guard bytes <= size, size > target || bytes == size else { throw DocumentIssue.write }
                    measured.append(.init(sourceName: source.lastPathComponent, bytes: bytes))
                    before += size
                    after += bytes
                    if size <= target { child.completedUnitCount = child.totalUnitCount }
                    return copy
                }
            }
        }
        return DocumentProduct(files: files, baseline: sources.count == 1 ? sources.first : nil,
                               before: before, after: after, target: target, compressionFiles: measured)
    }

    private static func optimize(_ source: URL, initial: URL, target: Int, progress: Progress) throws -> URL {
        guard target > 0, try initial.bytes() > target, let doc = PDFDocument(url: source) else { return initial }
        var nativeEdges = [Int]()
        for index in 0..<doc.pageCount {
            try PDFProcessor.check(progress)
            let eligible = try autoreleasepool {
                guard let page = doc.page(at: index) else { return false }
                return try PDFTextVisibility.permitsRasterCompression(page) { nativeEdges.append($0) }
            }
            guard eligible, nativeEdges.count == index + 1 else { return initial }
        }
        let options = CompressionPolicy.scans
        progress.totalUnitCount = Int64(doc.pageCount * options.count)
        progress.completedUnitCount = 0
        for (edge, quality) in options {
            try PDFProcessor.check(progress)
            let candidate = initial.deletingLastPathComponent().appending(path: "\(edge).pdf")
            var bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
            guard let context = CGContext(candidate as CFURL, mediaBox: &bounds, nil) else { throw DocumentIssue.write }
            do {
                defer { context.closePDF() }
                for i in 0..<doc.pageCount {
                    try autoreleasepool {
                        try PDFProcessor.check(progress)
                        guard let page = doc.page(at: i), let ref = page.pageRef,
                              let cg = PDFRaster.compression.render(ref, maximumEdge: min(edge, nativeEdges[i]))
                        else { throw DocumentIssue.invalid }
                        var box = CGRect(origin: .zero, size: try dimensions(page))
                        // Render once at the candidate size. Holding a 2400 px
                        // raster and drawing a second bitmap for each pass
                        // wastes memory on every page of a large scan.
                        let adjusted = CompressionPolicy.quality(quality, pixels: nativeEdges[i])
                        guard let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: adjusted),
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
            try PDFProcessor.check(progress)
            try DocumentDisk.verify(candidate, pages: doc.pageCount)
            if try candidate.bytes() <= target { return candidate }
            DocumentDisk.clean(candidate)
            if CompressionPolicy.atQualityFloor(quality, pixels: nativeEdges.max() ?? 0) { break }
        }
        return initial
    }

    static func redact(_ doc: PDFDocument, step: DocumentStep, to url: URL, progress: Progress) throws {
        let plan = try RedactionPlan(doc, text: step.text, progress: progress)
        let marks = try plan.validatedMarks(step)
        let folder = url.deletingLastPathComponent()
        let flat = folder.appending(path: UUID().uuidString + ".pdf")
        defer { DocumentDisk.clean(flat) }
        progress.totalUnitCount = Int64(marks.count * 2)
        progress.completedUnitCount = 0
        try RedactionOutput.flatten(doc, plan: plan, marks: marks, to: flat, progress: progress)
        try RedactionOutput.verify(flat, source: doc, plan: plan, marks: marks, progress: progress)
        try PDFProcessor.check(progress)
        try FileManager.default.moveItem(at: flat, to: url)
    }
}
