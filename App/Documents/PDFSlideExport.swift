import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import ZIPFoundation

/// One deck per PDF. Keep the render and encoder bounded to the current
/// visible page, and don't return any of a batch until every package verifies.
enum PDFSlideExport {
    static func run(_ sources: [URL], aspect: PagePresentation.Aspect, in folder: URL,
                    progress: Progress) throws -> [URL] {
        guard !sources.isEmpty else { throw DocumentIssue.invalid }
        var total = 0
        var counts: [Int] = []
        for (index, source) in sources.enumerated() {
            try PDFProcessor.check(progress)
            do {
                let count = try autoreleasepool { try PDFProcessor.openForCopying(source).pageCount }
                guard count > 0, count <= PDFBook.limit, total <= Int.max - count - sources.count
                else { throw PDFProcessor.Failure.limit }
                total += count
                counts.append(count)
            } catch {
                try report(error, index: index, sources: sources, progress: progress)
            }
        }
        progress.completedUnitCount = 0
        progress.totalUnitCount = Int64(total + sources.count)
        let stage = folder.appending(path: UUID().uuidString)
        var complete = false
        defer { if !complete { DocumentDisk.clean(stage) } }
        do { _ = try DocumentDisk.directory(stage) }
        catch {
            try PDFProcessor.check(progress)
            throw DocumentIssue.write
        }
        var output = [URL]()
        for (index, source) in sources.enumerated() {
            try PDFProcessor.check(progress)
            do {
                let deck = try autoreleasepool {
                    let document = try PDFProcessor.openForCopying(source)
                    guard document.pageCount == counts[index] else { throw DocumentIssue.invalid }
                    let url = try DocumentDisk.available(stage, source.stem, "pptx", generated: true)
                    try PagePresentation.write(to: url, count: document.pageCount, aspect: aspect,
                                               check: { try PDFProcessor.check(progress) }) { page in
                        try autoreleasepool {
                            let image = try render(document, index: page, progress: progress)
                            progress.completedUnitCount += 1
                            return image
                        }
                    }
                    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
                    try verify(url, pages: document.pageCount, progress: progress)
                    return url
                }
                output.append(deck)
                progress.completedUnitCount += 1
            } catch {
                try report(error, index: index, sources: sources, progress: progress)
            }
        }
        try PDFProcessor.check(progress)
        complete = true
        return output
    }

    private static func report(_ error: Error, index: Int, sources: [URL], progress: Progress) throws -> Never {
        try PDFProcessor.check(progress)
        if error is CancellationError { throw CancellationError() }
        let issue = PDFImageExport.safeError(error, fallback: DocumentIssue(
            "未能完成演示文稿。请检查空间，或拆分 PDF 后重试。",
            "Could not complete the presentation. Check available space or split the PDF."))
        guard sources.count > 1 else { throw issue }
        throw PDFImageExport.FileFailure(index: index, name: PDFImageExport.displayName(sources[index].lastPathComponent),
                                         reason: issue.localizedDescription)
    }

    private static func render(_ pdf: PDFDocument, index: Int, progress: Progress) throws -> PagePresentation.Page {
        guard let page = pdf.page(at: index) else { throw PDFProcessor.Failure.missingPage(index + 1) }
        try PDFWordVisibility.checkOverlays(page, index: index)
        guard let ref = page.pageRef, let raster = PDFRaster.png.render(ref, maximumEdge: 2400) else {
            throw PDFProcessor.Failure.render(index + 1)
        }
        try PDFProcessor.check(progress)
        let data = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw DocumentIssue.write
        }
        CGImageDestinationAddImage(writer, raster, [kCGImageDestinationLossyCompressionQuality: 0.93] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw DocumentIssue.write }
        return PagePresentation.Page(jpeg: data as Data, width: raster.width, height: raster.height)
    }

    /// Read each stored entry back in chunks, including the image data.
    static func verify(_ url: URL, pages: Int, progress: Progress) throws {
        try PDFProcessor.check(progress)
        guard (1...PDFBook.limit).contains(pages) else { throw DocumentIssue.invalid }
        var expected: Set<String> = [
            "[Content_Types].xml", "_rels/.rels", "ppt/presentation.xml", "ppt/_rels/presentation.xml.rels",
            "ppt/presProps.xml", "ppt/slideMasters/slideMaster1.xml", "ppt/slideMasters/_rels/slideMaster1.xml.rels",
            "ppt/slideLayouts/slideLayout1.xml", "ppt/slideLayouts/_rels/slideLayout1.xml.rels", "ppt/theme/theme1.xml"
        ]
        for n in 1...pages {
            expected.insert("ppt/slides/slide\(n).xml")
            expected.insert("ppt/slides/_rels/slide\(n).xml.rels")
            expected.insert("ppt/media/image\(n).jpg")
        }
        let archive = try Archive(url: url, accessMode: .read)
        for entry in archive {
            guard expected.remove(entry.path) != nil, entry.type == .file, entry.uncompressedSize > 0 else {
                throw DocumentIssue.write
            }
            var remaining = entry.uncompressedSize
            let crc = try archive.extract(entry, skipCRC32: false) { bytes in
                try PDFProcessor.check(progress)
                guard UInt64(bytes.count) <= remaining else { throw DocumentIssue.write }
                remaining -= UInt64(bytes.count)
            }
            guard remaining == 0, crc == entry.checksum else { throw DocumentIssue.write }
        }
        guard expected.isEmpty else { throw DocumentIssue.write }
    }
}
