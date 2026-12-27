import ImageIO
import PDFKit
import UIKit
import UniformTypeIdentifiers

/// Single implementation for the file tab, a saved workflow and selected pages.
/// Build into a fresh folder so failures never expose a partial batch or replace an input.
enum PDFImageExport {
    static func run(_ files: [URL], format: DocumentTool, in folder: URL, progress: Progress) throws -> [URL] {
        guard [.png, .jpg, .long].contains(format), !files.isEmpty else { throw DocumentIssue.invalid }
        var total = 0
        for url in files {
            try PDFProcessor.check(progress)
            let pages = try PDFProcessor.openForCopying(url).pageCount
            guard pages <= PDFBook.limit, total <= Int.max - pages else { throw PDFProcessor.Failure.limit }
            total += pages
        }
        let output = try DocumentDisk.directory(folder.appending(path: UUID().uuidString))
        var complete = false
        defer { if !complete { DocumentDisk.clean(output) } }
        progress.completedUnitCount = 0
        progress.totalUnitCount = Int64(total)
        var results = [URL]()
        for (index, url) in files.enumerated() {
            try PDFProcessor.check(progress)
            try autoreleasepool {
                let document = try PDFProcessor.openForCopying(url)
                let prefix = files.count > 1 ? String(format: "%03d-", index + 1) : ""
                if format == .long {
                    let image = output.appendingPathComponent(prefix + tr("长图", "Long image") + ".png")
                    try PageEngine.longImage(document, to: image, progress: progress)
                    try DocumentDisk.verify(image)
                    results.append(image)
                    return
                }
                for number in 0..<document.pageCount {
                    try PDFProcessor.check(progress)
                    try autoreleasepool {
                        guard let page = document.page(at: number) else { throw PDFProcessor.Failure.missingPage(number + 1) }
                        try PDFWordVisibility.checkOverlays(page, index: number)
                        guard let ref = page.pageRef, let raster = PDFRaster.png.render(ref) else {
                            throw PDFProcessor.Failure.render(number + 1)
                        }
                        let name = prefix + String(format: "第%03d页", number + 1) + "." + format.rawValue
                        let target = output.appendingPathComponent(name)
                        try PDFProcessor.check(progress)
                        if format == .png {
                            guard PDFRaster.writePNG(raster, to: target) else { throw DocumentIssue.write }
                        } else {
                            guard let destination = CGImageDestinationCreateWithURL(
                                target as CFURL, UTType.jpeg.identifier as CFString, 1, nil
                            ) else { throw DocumentIssue.write }
                            let options = [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
                            CGImageDestinationAddImage(destination, raster, options)
                            guard CGImageDestinationFinalize(destination) else { throw DocumentIssue.write }
                        }
                        try DocumentDisk.verify(target)
                        results.append(target)
                        progress.completedUnitCount += 1
                    }
                }
            }
        }
        try PDFProcessor.check(progress)
        guard results.count == (format == .long ? files.count : total) else { throw DocumentIssue.write }
        complete = true
        return results
    }
}
