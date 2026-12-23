#if canImport(PDFKit)
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import XCTest
@testable import ToolboxCore

final class PDFProcessorTests: XCTestCase {
    private func workspace() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// Generate local vector pages with actual selectable text, or just a rectangle for a scan.
    private func makePDF(in folder: URL, labels: [String], options: [String: Any] = [:]) throws -> URL {
        let url = folder.appendingPathComponent(UUID().uuidString + ".pdf")
        var box = CGRect(x: 0, y: 0, width: 240, height: 300)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, options as CFDictionary))
        let font = CTFontCreateWithName("Helvetica" as CFString, 16, nil)
        for label in labels {
            context.beginPDFPage(nil)
            if label.isEmpty {
                context.fill(CGRect(x: 10, y: 10, width: 20, height: 20))
            } else {
                let text = NSAttributedString(string: label, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                context.textPosition = CGPoint(x: 20, y: 150)
                CTLineDraw(CTLineCreateWithAttributedString(text as CFAttributedString), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    private func labels(_ document: PDFDocument) -> [String] {
        (0..<document.pageCount).map { document.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    }

    func testMergePreservesOrderTextAndIndependentRotations() throws {
        let folder = try workspace()
        let a = try makePDF(in: folder, labels: ["A", "B"])
        let b = try makePDF(in: folder, labels: ["C"])
        let original = try Data(contentsOf: a)
        let pages = try PDFProcessor.inspect(a, name: "第一份")
        XCTAssertEqual(pages.map(\.index), [0, 1])
        let other = try PDFProcessor.inspect(b, name: "第二份")
        var first = pages[1]
        first.rotation = 90
        let copy = PDFLeaf(file: a, name: first.name, index: 1, rotation: 270)
        let progress = Progress(totalUnitCount: 0)
        let urls = try PDFProcessor.export([first, other[0], copy, pages[0]], as: .combined, to: folder, progress: progress)
        XCTAssertEqual(urls.count, 1)
        let merged = try XCTUnwrap(PDFDocument(url: urls[0]))
        XCTAssertEqual(labels(merged), ["B", "C", "B", "A"])
        XCTAssertEqual((0..<merged.pageCount).compactMap { merged.page(at: $0)?.rotation }, [90, 0, 270, 0])
        XCTAssertEqual(try Data(contentsOf: a), original)
        XCTAssertEqual(progress.fractionCompleted, 1)
        var reimported = try PDFProcessor.inspect(urls[0], name: "合并")[0]
        reimported.rotation = 90
        let parts = try PDFProcessor.export([reimported], as: .split, to: folder, progress: Progress(totalUnitCount: 1))
        XCTAssertEqual(PDFDocument(url: parts[0])?.page(at: 0)?.rotation, 180)
    }

    func testImageOnlyPageBecomesReadableMarkdownAndTextWithoutChangingPDF() throws {
        let folder = try workspace()
        let url = folder.appendingPathComponent("扫描件.pdf")
        let pixels = try XCTUnwrap(CGContext(
            data: nil, width: 1200, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let rect = CGRect(x: 0, y: 0, width: 1200, height: 600)
        pixels.setFillColor(gray: 1, alpha: 1)
        pixels.fill(rect)
        pixels.setFillColor(gray: 0, alpha: 1)
        pixels.textPosition = CGPoint(x: 80, y: 260)
        let line = NSAttributedString(string: "OCEAN GARDEN", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 92, nil)
        ])
        CTLineDraw(CTLineCreateWithAttributedString(line), pixels)
        let bitmap = try XCTUnwrap(pixels.makeImage())
        var box = rect
        let document = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        document.beginPDFPage(nil)
        document.draw(bitmap, in: box)
        document.endPDFPage()
        document.closePDF()
        let original = try Data(contentsOf: url)
        let progress = Progress(totalUnitCount: -1)
        let markdown = try DocumentMarkdown.convert(url, title: "扫描件", progress: progress)
        XCTAssertEqual(progress.fractionCompleted, 1)
        XCTAssertTrue(markdown.contains(PDFPageText.notice))
        XCTAssertTrue(markdown.uppercased().contains("GARDEN"))
        let pages = try PDFProcessor.inspect(url, name: "扫描件")
        let output = try PDFProcessor.export(pages, as: .text, to: folder, progress: Progress(totalUnitCount: 0))
        let plain = try String(contentsOf: XCTUnwrap(output.first), encoding: .utf8)
        XCTAssertTrue(plain.contains(PDFPageText.notice) && plain.uppercased().contains("OCEAN"))
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testSplitAndExtractFollowSelectedOrder() throws {
        let folder = try workspace()
        let input = try makePDF(in: folder, labels: ["ALPHA", "BETA", "GAMMA"])
        let pages = try PDFProcessor.inspect(input, name: "示例")
        let selection = [pages[2], pages[0]]
        let parts = try PDFProcessor.export(selection, as: .split, to: folder, progress: Progress(totalUnitCount: 2))
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(try parts.map { labels(try XCTUnwrap(PDFDocument(url: $0))) }, [["GAMMA"], ["ALPHA"]])
        let files = try PDFProcessor.export(selection, as: .text, to: folder, progress: Progress(totalUnitCount: 2))
        let text = try String(contentsOf: XCTUnwrap(files.first), encoding: .utf8)
        XCTAssertEqual(text.split(whereSeparator: \.isWhitespace), ["GAMMA", "ALPHA"])
    }

    func testImagesUseSelectedOrderCropAndCombinedRotation() throws {
        let folder = try workspace()
        let raw = folder.appendingPathComponent("raw.pdf")
        let source = folder.appendingPathComponent("source.pdf")
        var media = CGRect(x: 0, y: 0, width: 1101, height: 500)
        let crop = CGRect(x: 40, y: 70, width: 100, height: 150)
        let writer = try XCTUnwrap(CGContext(raw as CFURL, mediaBox: &media, nil))
        writer.beginPDFPage(nil)
        writer.setFillColor(gray: 0, alpha: 1)
        writer.fill(CGRect(x: crop.minX, y: crop.minY, width: crop.width / 2, height: crop.height))
        writer.endPDFPage()
        for _ in 0..<2 {
            writer.beginPDFPage(nil)
            writer.fill(CGRect(x: 10, y: 10, width: 10, height: 10))
            writer.endPDFPage()
        }
        writer.closePDF()
        let document = try XCTUnwrap(PDFDocument(url: raw))
        let first = try XCTUnwrap(document.page(at: 0))
        first.setBounds(crop, for: .cropBox)
        first.rotation = 90
        XCTAssertTrue(document.write(to: source))
        let original = try Data(contentsOf: source)

        var book = PDFBook()
        try book.append(PDFProcessor.inspect(source, name: "裁剪示例"))
        try book.select("1")
        try book.duplicate()
        book.rotate() // Only the copy gets another quarter turn.
        book.reverse()
        try book.select("4,2,3")
        let progress = Progress(totalUnitCount: 0)
        let files = try PDFProcessor.export(book.selectedPages, as: .images, to: folder, progress: progress)
        XCTAssertEqual(files.map(\.lastPathComponent), ["第001页.png", "第002页.png", "第003页.png"])
        XCTAssertEqual(progress.fractionCompleted, 1)
        XCTAssertEqual(try Data(contentsOf: source), original)
        let images = try files.map { file -> CGImage in
            let png = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
            let type = try XCTUnwrap(CGImageSourceGetType(png))
            XCTAssertEqual(type as String, "public.png")
            return try XCTUnwrap(CGImageSourceCreateImageAtIndex(png, 0, nil))
        }
        XCTAssertEqual(images.map(\.width), [2400, 300, 450])
        XCTAssertEqual(images.map(\.height), [1090, 450, 300])
        // Effective 180°: the black left half of the offset crop moves to the right.
        let copy = try XCTUnwrap(images.dropFirst().first)
        func brightness(x: Int) throws -> UInt8 {
            let pixel = try XCTUnwrap(copy.cropping(to: CGRect(x: x, y: copy.height / 2, width: 1, height: 1)))
            let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                                  bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return try XCTUnwrap(context.data).load(as: UInt8.self)
        }
        XCTAssertGreaterThan(try brightness(x: 75), 240)
        XCTAssertLessThan(try brightness(x: 225), 15)
    }

    func testImagesRollbackPublicationOnNameConflictAndRejectExcessPages() throws {
        let folder = try workspace()
        let input = try makePDF(in: folder, labels: ["A", "B"])
        let pages = try PDFProcessor.inspect(input, name: "示例")
        let other = folder.appendingPathComponent("第002页.png")
        let original = Data("existing".utf8)
        try original.write(to: other)
        let progress = Progress(totalUnitCount: 0)
        XCTAssertThrowsError(try PDFProcessor.export(pages, as: .images, to: folder, progress: progress))
        XCTAssertEqual(try Data(contentsOf: other), original)
        let excess = Array(repeating: pages[0], count: PDFBook.limit + 1)
        XCTAssertThrowsError(try PDFProcessor.export(excess, as: .images, to: folder, progress: progress)) {
            XCTAssertTrue($0.localizedDescription.contains(String(PDFBook.limit)))
        }
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)),
                       Set([input.lastPathComponent, other.lastPathComponent]))
    }

    func testCompressionKeepsTextAndOnlyUsesSourceForUneditedWholeDocument() throws {
        let folder = try workspace()
        let input = try makePDF(in: folder, labels: ["A", "B"])
        let pages = try PDFProcessor.inspect(input, name: "示例")
        let whole = try PDFProcessor.export(pages, as: .compressed, to: folder, progress: Progress(totalUnitCount: 2))
        XCTAssertLessThanOrEqual(try Data(contentsOf: whole[0]).count, try Data(contentsOf: input).count)
        XCTAssertEqual(labels(try XCTUnwrap(PDFDocument(url: whole[0]))), ["A", "B"])
        let edited = try PDFProcessor.export([pages[1], pages[0]], as: .compressed, to: workspace(), progress: Progress(totalUnitCount: 2))
        XCTAssertEqual(labels(try XCTUnwrap(PDFDocument(url: edited[0]))), ["B", "A"])
    }

    func testRejectsInvalidEncryptedAndTextlessInput() throws {
        let folder = try workspace()
        let invalid = folder.appendingPathComponent("invalid.pdf")
        try Data("invalid".utf8).write(to: invalid)
        XCTAssertThrowsError(try PDFProcessor.inspect(invalid, name: "损坏"))
        let locked = try makePDF(in: folder, labels: ["A"], options: [
            kCGPDFContextOwnerPassword as String: "owner", kCGPDFContextUserPassword as String: "reader"
        ])
        XCTAssertThrowsError(try PDFProcessor.inspect(locked, name: "加密")) {
            XCTAssertTrue($0.localizedDescription.contains("已锁定"))
        }
        XCTAssertThrowsError(try DocumentMarkdown.convert(locked, title: "加密")) {
            XCTAssertTrue($0.localizedDescription.contains("已锁定"))
        }
        let scan = try makePDF(in: folder, labels: [""])
        let pages = try PDFProcessor.inspect(scan, name: "扫描")
        XCTAssertThrowsError(try PDFProcessor.export(pages, as: .text, to: folder, progress: Progress(totalUnitCount: 1))) {
            XCTAssertTrue($0.localizedDescription.contains("文字层"))
        }
    }

    func testReadableProtectedPDFAllowsMarkdownButCannotBeRewritten() throws {
        let folder = try workspace()
        let source = try makePDF(in: folder, labels: ["READABLE"], options: [
            kCGPDFContextOwnerPassword as String: "owner",
            kCGPDFContextAccessPermissions as String: CGPDFAccessPermissions.allowsContentCopying.rawValue
        ])
        let original = try Data(contentsOf: source)
        let document = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertTrue(document.isEncrypted)
        XCTAssertFalse(document.isLocked)
        XCTAssertTrue(document.allowsCopying)
        let markdown = try DocumentMarkdown.convert(source, title: "示例")
        XCTAssertTrue(markdown.contains("## 第 1 页\n\nREADABLE"))
        XCTAssertThrowsError(try PDFProcessor.inspect(source, name: "示例")) {
            XCTAssertTrue($0.localizedDescription.contains("已加密"))
        }
        // Even direct requests that did not go through inspection must recheck the source.
        let leaf = PDFLeaf(file: source, name: "示例", index: 0)
        for mode in PDFOutput.allCases {
            XCTAssertThrowsError(try PDFProcessor.export([leaf], as: mode, to: folder, progress: Progress(totalUnitCount: 1))) {
                XCTAssertTrue($0.localizedDescription.contains("已加密"))
            }
        }
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [source.lastPathComponent])
    }

    func testReadablePDFForbiddingCopyCannotBeExtracted() throws {
        let source = try makePDF(in: workspace(), labels: ["SAMPLE"], options: [
            kCGPDFContextOwnerPassword as String: "owner", kCGPDFContextAllowsCopying as String: false
        ])
        let document = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertFalse(document.isLocked)
        XCTAssertFalse(document.allowsCopying)
        XCTAssertThrowsError(try DocumentMarkdown.convert(source, title: "示例")) {
            XCTAssertTrue($0.localizedDescription.contains("不允许复制"))
        }
        XCTAssertThrowsError(try PDFProcessor.inspect(source, name: "示例")) {
            XCTAssertTrue($0.localizedDescription.contains("不允许复制"))
        }
    }

    func testCancellationAndMissingPagesLeaveNoPartialFiles() throws {
        let folder = try workspace()
        let input = try makePDF(in: folder, labels: ["A"])
        let pages = try PDFProcessor.inspect(input, name: "示例")
        let progress = Progress(totalUnitCount: 1)
        progress.cancel()
        for mode in [PDFOutput.combined, .images] {
            XCTAssertThrowsError(try PDFProcessor.export(pages, as: mode, to: folder, progress: progress)) {
                XCTAssertTrue($0 is CancellationError)
            }
        }
        let missing = PDFLeaf(file: input, name: "示例", index: 1)
        for mode in [PDFOutput.split, .images] {
            XCTAssertThrowsError(try PDFProcessor.export(pages + [missing], as: mode, to: folder,
                                                        progress: Progress(totalUnitCount: 2)))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [input.lastPathComponent])
    }
}
#endif
