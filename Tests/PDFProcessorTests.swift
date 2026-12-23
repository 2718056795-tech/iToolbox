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

    private func scan(in folder: URL) throws -> URL {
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
        return url
    }

    func testImageOnlyPageBecomesReadableMarkdownAndTextWithoutChangingPDF() throws {
        let folder = try workspace()
        let url = try scan(in: folder)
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

    func testSearchablePDFReopensWithNativeTextScanBlankAndRepeatedPagesInOrder() throws {
        let folder = try workspace()
        let image = try scan(in: folder)
        let original = try Data(contentsOf: image)
        let input = try makePDF(in: folder, labels: ["ALPHA ALPHA", ""])
        let pages = try PDFProcessor.inspect(input, name: "原件")
        let scan = try PDFProcessor.inspect(image, name: "扫描")[0]
        let copy = PDFLeaf(file: input, name: "原件", index: 0, rotation: 90)
        let progress = Progress(totalUnitCount: 0)
        let files = try PDFProcessor.export([pages[0], scan, pages[1], copy], as: .searchable,
                                            to: folder, progress: progress)
        XCTAssertEqual(files.map(\.lastPathComponent), ["可搜索.pdf"])
        XCTAssertEqual(progress.fractionCompleted, 1)
        let document = try XCTUnwrap(PDFDocument(url: files[0]))
        XCTAssertEqual(document.pageCount, 4)
        XCTAssertEqual(document.page(at: 3)?.rotation, 90)
        XCTAssertEqual(document.findString("ALPHA", withOptions: []).count, 4)
        let scanned = try XCTUnwrap(document.page(at: 1))
        for word in ["OCEAN", "GARDEN"] {
            let matches = document.findString(word, withOptions: .caseInsensitive)
            XCTAssertEqual(matches.count, 1, "合成扫描页读取为「\(scanned.string ?? "")」，" +
                           "区分大小写时 \(word) 命中 \(document.findString(word, withOptions: []).count) 次")
            let match = try XCTUnwrap(matches.first?.pages.first)
            XCTAssertEqual(document.index(for: match), 1)
        }
        XCTAssertNil(PDFSearch.sample(document.page(at: 2)?.string))
        XCTAssertEqual(try Data(contentsOf: image), original)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)),
                       Set([image.lastPathComponent, input.lastPathComponent, "可搜索.pdf"]))
        // A hit on the following page cannot stand in for the missing layer on page 3.
        let alpha = try XCTUnwrap(PDFSearch.Probe(source: "ALPHA ALPHA"))
        let garden = try XCTUnwrap(PDFSearch.Probe(source: "GARDEN"))
        XCTAssertThrowsError(try PDFSearch.verify(files[0], samples: [alpha, garden, alpha, nil], progress: progress)) {
            XCTAssertTrue($0.localizedDescription.contains("第 3 页"))
        }
    }

    func testRepeatedScanKeepsBothWordsOnEachExportedPage() throws {
        let folder = try workspace()
        let image = try scan(in: folder)
        let first = try XCTUnwrap(PDFProcessor.inspect(image, name: "扫描").first)
        let second = PDFLeaf(file: first.file, name: first.name, index: first.index)
        let files = try PDFProcessor.export([first, second], as: .searchable, to: folder,
                                            progress: Progress(totalUnitCount: 0))
        let output = try XCTUnwrap(files.first)
        let result = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(result.pageCount, 2)
        for word in ["OCEAN", "GARDEN"] {
            let matches = result.findString(word, withOptions: .caseInsensitive)
            let pages = try matches.map { result.index(for: try XCTUnwrap($0.pages.first)) }
            XCTAssertEqual(pages.sorted(), [0, 1], "合成扫描页的 \(word) 命中次数或位置错误，实际文本为 \(labels(result))")
        }
    }

    func testScanLayerRejectsMissingWordsAndLinesEvenIfTheFirstWordIsSearchable() throws {
        let folder = try workspace()
        let image = try scan(in: folder)
        let input = try XCTUnwrap(PDFDocument(url: image))
        let source = try XCTUnwrap(input.page(at: 0))
        let progress = Progress(totalUnitCount: 1)
        let full = try XCTUnwrap(PDFSearch.Probe(recognized: ["OCEAN GARDEN"]))
        let first = try XCTUnwrap(PDFSearch.Probe(source: "OCEAN GARDEN"))
        XCTAssertEqual(full.terms, ["OCEAN", "GARDEN"])
        XCTAssertEqual(first.terms, ["OCEAN"])

        // Keep the exact same image under both layers. Only the invisible text differs.
        func layer(_ text: String, name: String) throws -> URL {
            let file = folder.appendingPathComponent(name)
            let line = PDFPageText.Line(text: text, bounds: CGRect(x: 0.067, y: 0.43, width: 0.63, height: 0.13))
            let output = try PDFSearch.overlay([line], on: source, rotation: 0, to: file,
                                               position: 1, progress: progress)
            XCTAssertEqual(output.findString("OCEAN", withOptions: []).count, 1,
                           "合成文件 \(name) 首词异常，实际文本为 \(labels(output))")
            XCTAssertEqual(output.findString("GARDEN", withOptions: []).count, text.contains("GARDEN") ? 1 : 0,
                           "合成文件 \(name) 末词异常，实际文本为 \(labels(output))")
            return file
        }
        let partial = try layer("OCEAN", name: "partial.pdf")
        try PDFSearch.verify(partial, samples: [first], progress: progress)
        XCTAssertThrowsError(try PDFSearch.verify(partial, samples: [full], progress: progress)) {
            XCTAssertTrue($0.localizedDescription.contains("第 1 页"))
        }
        let complete = try layer("OCEAN GARDEN", name: "complete.pdf")
        try PDFSearch.verify(complete, samples: [full], progress: progress)
        // Both end terms remain searchable. A missing middle line must still fail.
        let missingLine = try XCTUnwrap(PDFSearch.Probe(recognized: ["OCEAN", "LIGHTHOUSE", "GARDEN"]))
        XCTAssertEqual(missingLine.terms, full.terms)
        XCTAssertThrowsError(try PDFSearch.verify(complete, samples: [missingLine], progress: progress)) {
            XCTAssertTrue($0.localizedDescription.contains("第 1 页"))
        }
    }

    func testSearchOverlayIsInvisibleAndSearchableInEnglishAndChinese() throws {
        let folder = try workspace()
        let original = try makePDF(in: folder, labels: [""])
        let input = try XCTUnwrap(PDFDocument(url: original))
        let source = try XCTUnwrap(input.page(at: 0))
        let lines = [
            PDFPageText.Line(text: "GARDEN", bounds: CGRect(x: 0.1, y: 0.65, width: 0.65, height: 0.15)),
            PDFPageText.Line(text: "查询文字", bounds: CGRect(x: 0.1, y: 0.25, width: 0.65, height: 0.15))
        ]
        let output = try PDFSearch.overlay(lines, on: source, rotation: 0,
                                           to: folder.appendingPathComponent("layer.pdf"), position: 1,
                                           progress: Progress(totalUnitCount: 1))
        let layer = try XCTUnwrap(output.page(at: 0))
        for line in lines {
            XCTAssertFalse(output.findString(line.text, withOptions: []).isEmpty,
                           "Initial layer missing \(line.text), got \(layer.string ?? "")")
        }
        let assembled = PDFDocument()
        assembled.insert(layer, at: 0)
        let file = folder.appendingPathComponent("final.pdf")
        XCTAssertTrue(assembled.write(to: file, withOptions: [.saveTextFromOCROption: true]))
        withExtendedLifetime(output) {}
        let reopened = try XCTUnwrap(PDFDocument(url: file))
        let page = try XCTUnwrap(reopened.page(at: 0))
        for line in lines {
            let found = try XCTUnwrap(reopened.findString(line.text, withOptions: []).first,
                                      "Final layer missing \(line.text), got \(page.string ?? "")")
            let bounds = found.bounds(for: page)
            XCTAssertEqual(bounds.midX, line.bounds.midX * 240, accuracy: 8)
            XCTAssertEqual(bounds.midY, line.bounds.midY * 300, accuracy: 8)
        }
        func pixels(_ page: PDFPage) throws -> Data {
            let rendered = try XCTUnwrap(PDFRaster.thumbnail.render(XCTUnwrap(page.pageRef)))
            let context = try XCTUnwrap(CGContext(data: nil, width: rendered.width, height: rendered.height,
                                                  bitsPerComponent: 8, bytesPerRow: rendered.width,
                                                  space: CGColorSpaceCreateDeviceGray(),
                                                  bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(rendered, in: CGRect(x: 0, y: 0, width: rendered.width, height: rendered.height))
            return Data(bytes: try XCTUnwrap(context.data), count: context.bytesPerRow * context.height)
        }
        XCTAssertEqual(try pixels(source), try pixels(page))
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

    /// Write native page dictionaries without asking PDFKit to reserialize an edited page.
    /// The rectangle fills only the left half of page one's unrotated crop.
    private func rotatedCropFixture() -> Data {
        let paint = "0 g 40 70 50 150 re f"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R 4 0 R 5 0 R] /Count 3 /Resources << >> >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 1101 500] /CropBox [40 70 140 220] /Rotate 90 /Contents 6 0 R >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 1101 500] /Contents 6 0 R >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] >>",
            "<< /Length \(paint.utf8.count) >>\nstream\n\(paint)\nendstream"
        ]
        var pdf = "%PDF-1.4\n"
        var offsets = [Int]()
        for (index, object) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { pdf += String(format: "%010d 00000 n \n", Int32(offset)) }
        pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(pdf.utf8)
    }

    func testImagesUseSelectedOrderCropAndCombinedRotation() throws {
        let folder = try workspace()
        let source = folder.appendingPathComponent("source.pdf")
        let original = rotatedCropFixture()
        try original.write(to: source)
        let document = try XCTUnwrap(CGPDFDocument(source as CFURL))
        XCTAssertEqual(document.numberOfPages, 3)
        let first = try XCTUnwrap(document.page(at: 1))
        XCTAssertEqual(first.getBoxRect(.mediaBox), CGRect(x: 0, y: 0, width: 1101, height: 500))
        XCTAssertEqual(first.getBoxRect(.cropBox), CGRect(x: 40, y: 70, width: 100, height: 150))
        XCTAssertEqual(first.rotationAngle, 90)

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
        // Read full, decoded raster rows. Cropping to a one-pixel CGImage
        // can cause ImageIO to decode a subsampled tile instead of one pixel.
        func brightness(_ image: CGImage, x: Int, y: Int) throws -> UInt8 {
            let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height,
                                                  bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceGray(),
                                                  bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let bytes = try XCTUnwrap(context.data)
            return withExtendedLifetime(context) {
                bytes.load(fromByteOffset: y * context.bytesPerRow + x, as: UInt8.self)
            }
        }
        // Also verify the unrotated painting, and the Core Graphics output
        // directly before PDFKit import or PNG encoding is involved.
        let raw = try XCTUnwrap(PDFRaster.png.render(first))
        XCTAssertLessThan(try brightness(raw, x: 225, y: 75), 15, "原始 PDF 直接栅格化后应为黑色")
        XCTAssertGreaterThan(try brightness(raw, x: 225, y: 225), 240)
        let unrotated = try XCTUnwrap(images.first)
        XCTAssertLessThan(try brightness(unrotated, x: 140, y: 777), 15, "第二页原位置应为黑色")
        XCTAssertGreaterThan(try brightness(unrotated, x: 400, y: 777), 240)
        // The first byte row is at the upper left. The source /Rotate
        // puts the black half on top, and the extra clockwise turn puts it on the right.
        let single = try XCTUnwrap(images.dropFirst(2).first)
        XCTAssertLessThan(try brightness(single, x: 225, y: 75), 15, "原页 90°，上半部应为黑色")
        XCTAssertGreaterThan(try brightness(single, x: 225, y: 225), 240, "原页 90°，下半部应为白色")
        let copy = try XCTUnwrap(images.dropFirst().first)
        XCTAssertGreaterThan(try brightness(copy, x: 75, y: 225), 240, "副本 180°，左半部应为白色")
        XCTAssertLessThan(try brightness(copy, x: 225, y: 225), 15, "副本 180°，右半部应为黑色")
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
        for leaf in [PDFLeaf(file: locked, name: "加密", index: 0), pages[0]] {
            XCTAssertThrowsError(try PDFProcessor.export([leaf], as: .searchable, to: folder, progress: Progress(totalUnitCount: 1))) {
                XCTAssertTrue($0.localizedDescription.contains(leaf.file == locked ? "已锁定" : "文字层"))
            }
        }
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)),
                       Set([invalid.lastPathComponent, locked.lastPathComponent, scan.lastPathComponent]))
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
        for mode in [PDFOutput.combined, .images, .searchable] {
            XCTAssertThrowsError(try PDFProcessor.export(pages, as: mode, to: folder, progress: progress)) {
                XCTAssertTrue($0 is CancellationError)
            }
        }
        let missing = PDFLeaf(file: input, name: "示例", index: 1)
        for mode in [PDFOutput.split, .images, .searchable] {
            XCTAssertThrowsError(try PDFProcessor.export(pages + [missing], as: mode, to: folder,
                                                        progress: Progress(totalUnitCount: 2)))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [input.lastPathComponent])
    }
}
#endif
