import CoreImage
import ImageIO
import PDFKit
import UIKit

enum Paper: String, Codable, CaseIterable {
    case a4 = "A4"
    case letter = "Letter"
    case fit = "Fit"
    var label: String { self == .fit ? tr("随图", "Fit") : rawValue }
    func size(_ image: CGSize, landscape: Bool) -> CGSize {
        if self == .fit {
            let factor = 842 / max(image.width, image.height)
            return CGSize(width: max(1, image.width * factor), height: max(1, image.height * factor))
        }
        let size = self == .a4 ? CGSize(width: 595.28, height: 841.89) : CGSize(width: 612, height: 792)
        return landscape ? CGSize(width: size.height, height: size.width) : size
    }
}

struct DocumentProduct {
    struct CompressionFile {
        let sourceName: String
        let bytes: Int

        func exceeds(_ target: Int) -> Bool { target > 0 && bytes > target }
    }

    var files: [URL]
    var baseline: URL?
    var before = 0
    var after = 0
    var target = 0
    // A workflow warning must never count as a miss on the current files.
    var earlierMiss = false
    var compressionFiles = [CompressionFile]()
    var tables: [ReviewTable] = []
    var book: PDFBook?
    var notice: String?
    var quality: WordQualityReport?
    var barcodes: BarcodeReport?
    var archiveFolder: URL?
    var misses: Int {
        guard target > 0 else { return 0 }
        if files.count == 1 { return after > target ? 1 : 0 }
        return compressionFiles.filter { $0.exceeds(target) }.count
    }
    var missed: Bool { earlierMiss || misses > 0 }
}

enum Imaging {
    static func decode(_ url: URL, edge: Int) throws -> UIImage {
        guard let source = ImageFileSource.open(url) else { throw DocumentIssue.invalid }
        return try thumbnail(source, index: 0, edge: edge)
    }
    static func decode(_ page: ImageFileSource.Page, edge: Int) throws -> UIImage {
        try thumbnail(page.open(), index: page.index, edge: edge)
    }
    private static func thumbnail(_ source: CGImageSource, index: Int, edge: Int) throws -> UIImage {
        let opts: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: edge,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, index, opts as CFDictionary)
        else { throw DocumentIssue.invalid }
        return UIImage(cgImage: cg)
    }
    static func canvas(_ size: CGSize, opaque: Bool = true, _ paint: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: format).image { r in
            if opaque {
                UIColor.white.setFill()
                r.fill(CGRect(origin: .zero, size: size))
            }
            paint(r.cgContext)
        }
    }
    /// Return the largest decoded edge so a batch of small originals does
    /// not repeat the same encoding for every remaining quality setting.
    @discardableResult static func render(
        _ pages: [ImageFileSource.Page], paper: Paper, horizontal: Bool, edge: Int, quality: CGFloat,
        to url: URL, progress: Progress
    ) throws -> Int {
        guard (1...PDFBook.limit).contains(pages.count), !DocumentDisk.fm.fileExists(atPath: url.path) else {
            throw DocumentIssue.write
        }
        var verified = false
        var largest = 0
        defer { if !verified { DocumentDisk.clean(url) } }
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let pdf = CGContext(url as CFURL, mediaBox: &box, nil) else { throw DocumentIssue.write }
        do {
            defer { pdf.closePDF() }
            for input in pages {
                try autoreleasepool {
                    try PDFProcessor.check(progress)
                    let image = try decode(input, edge: edge)
                    let size = paper.size(image.size, landscape: horizontal)
                    var page = CGRect(origin: .zero, size: size)
                    pdf.beginPage(mediaBox: &page)
                    let scale = min(size.width / image.size.width, size.height / image.size.height)
                    let rect = CGRect(
                        x: (size.width - image.size.width * scale) / 2,
                        y: (size.height - image.size.height * scale) / 2,
                        width: image.size.width * scale, height: image.size.height * scale)
                    let flat = canvas(image.size) { _ in image.draw(at: .zero) }
                    let pixels = Int(max(image.size.width, image.size.height))
                    largest = max(largest, pixels)
                    let adjusted = CompressionPolicy.quality(quality, pixels: pixels)
                    guard let data = flat.jpegData(compressionQuality: adjusted),
                        let provider = CGDataProvider(data: data as CFData),
                        let encoded = CGImage(
                            jpegDataProviderSource: provider, decode: nil,
                            shouldInterpolate: true, intent: .defaultIntent)
                    else { throw DocumentIssue.write }
                    pdf.draw(encoded, in: rect)
                    pdf.endPage()
                    progress.completedUnitCount += 1
                }
            }
        }
        try PDFProcessor.check(progress)
        try DocumentDisk.verify(url, pages: pages.count)
        verified = true
        return largest
    }

    static func compose(
        _ files: [URL], paper: Paper, horizontal: Bool, target: Int,
        folder: URL, progress: Progress
    ) throws -> DocumentProduct {
        guard !files.isEmpty, files.count <= PDFBook.limit, target >= 0 else { throw DocumentIssue.invalid }
        try PDFProcessor.check(progress)
        let pages = try ImageFileSource.documentPages(files, limit: PDFBook.limit)
        let options = CompressionPolicy.photos
        progress.totalUnitCount = Int64(pages.count * (target == 0 ? 1 : options.count))
        var original: URL?
        var selected: URL?
        var completed = false
        defer {
            if !completed {
                if let original { DocumentDisk.clean(original) }
                if let selected, selected != original { DocumentDisk.clean(selected) }
            }
        }
        for (index, pair) in options.enumerated() {
            let url = try DocumentDisk.available(folder, "Image-\(index)", "pdf")
            let largest = try render(
                pages, paper: paper, horizontal: horizontal, edge: pair.0, quality: pair.1, to: url, progress: progress)
            selected = url
            if original == nil { original = url }
            let count = try url.bytes()
            if target == 0 || count <= target { break }
            if url != original { DocumentDisk.clean(url) }
            selected = nil
            if CompressionPolicy.atQualityFloor(pair.quality, pixels: largest) { break }
        }
        guard let original else { throw DocumentIssue.invalid }
        let best = selected ?? original
        let before = try original.bytes()
        let bytes = try best.bytes()
        try PDFProcessor.check(progress)
        progress.completedUnitCount = progress.totalUnitCount
        completed = true
        return DocumentProduct(files: [best], baseline: original, before: before, after: bytes, target: target)
    }
}
