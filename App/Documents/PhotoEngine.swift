import CoreImage
import UIKit

enum ScanStyle: String, CaseIterable, Codable {
    case original, enhance, mono, clean
    var label: String {
        switch self {
        case .original: return tr("原色", "Original")
        case .enhance: return tr("增强", "Enhance")
        case .mono: return tr("黑白", "B&W")
        case .clean: return tr("去灰底与阴影", "Remove shadows")
        }
    }
}

enum PhotoEngine {
    static let context = CIContext(options: [.cacheIntermediates: false])
    static func process(_ image: UIImage, style: ScanStyle, ink: Bool = false) throws -> UIImage {
        guard let cg = image.cgImage else { throw DocumentIssue.invalid }
        let source = CIImage(cgImage: cg)
        var result = source
        let extent = source.extent
        if style == .clean || ink {
            let gray = source.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            let background = gray.clampedToExtent().applyingFilter(
                "CIMorphologyMaximum", parameters: ["inputRadius": 12]
            )
            .applyingGaussianBlur(sigma: 10).cropped(to: extent)
            result = background.applyingFilter("CIDivideBlendMode", parameters: [kCIInputBackgroundImageKey: gray])
                .applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.4])
        } else if style == .enhance {
            result = source.applyingFilter(
                "CIColorControls", parameters: [kCIInputContrastKey: 1.18, kCIInputBrightnessKey: 0.05]
            )
            .applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 0.55])
        } else if style == .mono {
            result = source.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
                .applyingFilter("CIColorThreshold", parameters: ["inputThreshold": 0.59])
        }
        if ink {
            result = result.applyingFilter("CIColorInvert").applyingFilter("CIMaskToAlpha")
                .applyingFilter(
                    "CIColorMatrix",
                    parameters: [
                        "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                        "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                        "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                    ])
        }
        guard let output = context.createCGImage(result, from: extent) else { throw DocumentIssue.write }
        return UIImage(cgImage: output)
    }
    static func filtered(_ files: [URL], step: DocumentStep, folder: URL, progress: Progress) throws -> [URL] {
        try filteredPages(files, step: step, folder: folder, progress: progress).files
    }

    static func filteredPages(_ files: [URL], step: DocumentStep, folder: URL, progress: Progress,
                              sources: PageSources = .init()) throws -> DocumentProduct {
        let pages = try ImageFileSource.documentPages(files, limit: PDFBook.limit)
        progress.totalUnitCount = Int64(pages.count)
        var outputs = [URL]()
        var complete = false
        defer { if !complete { outputs.forEach(DocumentDisk.clean) } }
        for (i, file) in pages.enumerated() {
            try autoreleasepool {
                try PDFProcessor.check(progress)
                let decoded = try Imaging.decode(file, edge: 2800)
                let original = step.correctPerspective && step.tool != .ink
                    ? try PerspectiveCorrection.correct(decoded, number: i + 1) : decoded
                let image = try process(original, style: step.style, ink: step.tool == .ink)
                let url = try DocumentDisk.available(folder, "Scan-\(i+1)", "png")
                guard let cg = image.cgImage, PDFRaster.writePNG(cg, to: url) else { throw DocumentIssue.write }
                outputs.append(url)
                try DocumentDisk.verify(url)
                progress.completedUnitCount += 1
            }
        }
        try PDFProcessor.check(progress)
        var product = DocumentProduct(files: outputs)
        if step.tool != .ink {
            for (page, file) in zip(pages, outputs) {
                product.pageSources.pages[file] = [sources.page(page.file, 0)]
            }
        }
        complete = true
        return product
    }

    // Render privately, then move without replacing any existing destination.
    // Only a successful move gives this attempt ownership for rollback.
    static func stagedOutputs(in folder: URL, progress: Progress, excluding names: Set<String> = [],
                              write: (URL) throws -> [URL]) throws -> [URL] {
        try PDFProcessor.check(progress)
        let stage = try DocumentDisk.directory(folder.appending(path: UUID().uuidString))
        defer { DocumentDisk.clean(stage) }
        let files = try write(stage)
        var outputs = [URL]()
        do {
            for file in files {
                try PDFProcessor.check(progress)
                guard file.deletingLastPathComponent().path == stage.path else { throw DocumentIssue.invalid }
                let url = try DocumentDisk.available(folder, file.stem, file.pathExtension, excluding: names, generated: true)
                try DocumentDisk.fm.moveItem(at: file, to: url)
                outputs.append(url)
            }
            try PDFProcessor.check(progress)
            return outputs
        } catch {
            outputs.forEach(DocumentDisk.clean)
            throw error
        }
    }

    static func cards(_ files: [URL], step: DocumentStep, folder: URL,
                      progress: Progress = Progress(totalUnitCount: 1)) throws -> [URL] {
        let pages = try ImageFileSource.documentPages(files, limit: 2)
        guard pages.count == 2 else {
            throw DocumentIssue("请分别选择正面和背面两张已裁边的照片。", "Choose exactly two cropped photos, front then back.")
        }
        let images = try pages.map { try Imaging.decode($0, edge: 1600) }
        let paper = CGSize(width: 595.28, height: 841.89)
        let factor = 72 / 25.4 * step.mark.scale
        let size = CGSize(width: 85.60 * factor, height: 53.98 * factor)
        func paint(_ c: CGContext) {
            let x = (paper.width - size.width) * step.mark.x
            let y = (paper.height - size.height * 2 - 48) * step.mark.y
            for (i, image) in images.enumerated() {
                let rect = CGRect(x: x, y: y + CGFloat(i) * (size.height + 48), width: size.width, height: size.height)
                c.saveGState()
                c.translateBy(x: rect.midX, y: rect.midY)
                let rotate = image.size.height > image.size.width
                c.rotate(by: (rotate ? .pi / 2 : 0) + (step.horizontal ? .pi : 0))
                let w = rotate ? rect.height : rect.width
                let h = rotate ? rect.width : rect.height
                image.draw(in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
                c.restoreGState()
                step.mark.draw(step.text, in: rect, context: c)
            }
        }
        return try stagedOutputs(in: folder, progress: progress) { stage in
            let pdf = stage.appending(path: "A4.pdf")
            let png = stage.appending(path: "A4.png")
            try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: paper)).writePDF(to: pdf) { ctx in
                ctx.beginPage()
                paint(ctx.cgContext)
            }
            try DocumentDisk.verify(pdf, pages: 1)
            try PDFProcessor.check(progress)
            let image = Imaging.canvas(CGSize(width: 1786, height: 2526)) { c in
                c.scaleBy(x: 3, y: 3)
                paint(c)
            }
            guard let cg = image.cgImage, PDFRaster.writePNG(cg, to: png) else { throw DocumentIssue.write }
            try DocumentDisk.verify(png)
            return [pdf, png]
        }
    }
}
