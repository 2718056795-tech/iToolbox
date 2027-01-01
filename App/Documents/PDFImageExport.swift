import ImageIO
import PDFKit
import UIKit
import UniformTypeIdentifiers

/// Single implementation for the file tab, a saved workflow and selected pages.
/// Build into a fresh folder so failures never expose a partial batch or replace an input.
enum PDFImageExport {
    /// A picker copy often has a random filename. A source label is display
    /// metadata only and must never be used to find or replace a file.
    static func displayName(_ name: String) -> String? {
        guard let label = DocumentFilename.sourceLabel(name), DocumentFilename.pdfStem(label) != nil else { return nil }
        return label
    }

    static func safeError(_ error: Error, fallback: DocumentIssue) -> Error {
        if error is PDFProcessor.Failure || error is DocumentIssue { return error }
        return fallback
    }

    struct FileFailure: LocalizedError {
        let index: Int
        let name: String?
        let reason: String

        func message(using source: String?) -> String {
            let position = tr("第 \(index + 1) 个文件", "File \(index + 1)")
            let label = source.map { " · " + $0 } ?? ""
            return position + label + "\n" + reason
        }

        var errorDescription: String? { message(using: name) }
    }

    // Keep the ordinal even for same-named files. Never append a provider
    // path or an underlying system diagnostic to the user-facing message.
    private static func withFile(_ files: [URL], at index: Int, progress: Progress,
                                 _ body: () throws -> Void) throws {
        try PDFProcessor.check(progress)
        do {
            try autoreleasepool { try body() }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try PDFProcessor.check(progress)
            let issue = safeError(error, fallback: .write)
            guard files.count > 1 else { throw issue }
            throw FileFailure(index: index, name: displayName(files[index].lastPathComponent),
                              reason: issue.localizedDescription)
        }
    }

    static func run(_ files: [URL], format: DocumentTool, in folder: URL, progress: Progress,
                    splitLong: Bool = false, part: ((Int, Range<Int>, URL) -> Void)? = nil) throws -> [URL] {
        guard [.png, .jpg, .long].contains(format), !files.isEmpty else { throw DocumentIssue.invalid }
        var total = 0
        var pageCounts = [Int]()
        for (index, url) in files.enumerated() {
            try withFile(files, at: index, progress: progress) {
                let pages = try PDFProcessor.openForCopying(url).pageCount
                guard pages <= PDFBook.limit, total <= Int.max - pages else { throw PDFProcessor.Failure.limit }
                total += pages
                pageCounts.append(pages)
            }
        }
        let output = folder.appending(path: UUID().uuidString)
        var complete = false
        defer { if !complete { DocumentDisk.clean(output) } }
        do { _ = try DocumentDisk.directory(output) }
        catch is CancellationError { throw CancellationError() }
        catch {
            try PDFProcessor.check(progress)
            throw DocumentIssue.write
        }
        progress.completedUnitCount = 0
        progress.totalUnitCount = Int64(total)
        var results = [URL]()
        var plannedImages = 0
        for (index, url) in files.enumerated() {
            try withFile(files, at: index, progress: progress) {
                let document = try PDFProcessor.openForCopying(url)
                // A matching batch total can still shift page ranges between inputs.
                guard document.pageCount == pageCounts[index] else { throw DocumentIssue.invalid }
                let prefix = files.count > 1 ? String(format: "%03d-", index + 1) : ""
                if format == .long {
                    let plan = try PageEngine.longPlan(document, split: splitLong, progress: progress)
                    plannedImages += plan.parts.count
                    for (n, segment) in plan.parts.enumerated() {
                        try autoreleasepool {
                            let suffix = plan.parts.count > 1 ? String(format: "-%03d", n + 1) : ""
                            let image = output.appendingPathComponent(prefix + tr("长图", "Long image") + suffix + ".png")
                            try PageEngine.longImage(document, plan: plan, part: segment, to: image, progress: progress)
                            try DocumentDisk.verify(image)
                            results.append(image)
                            part?(index, segment.indices, image)
                        }
                    }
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
        guard results.count == (format == .long ? plannedImages : total),
              progress.completedUnitCount == Int64(total) else { throw DocumentIssue.write }
        complete = true
        return results
    }
}
