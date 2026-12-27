#if targetEnvironment(simulator)
import PDFKit
import UIKit
import XCTest

@testable import iToolbox

final class PrintLayoutDocumentTests: XCTestCase {
    private var root: URL!
    private var settings = PrintLayoutSettings()
    private let bounds = CGRect(x: 0, y: 0, width: 240, height: 360)

    override func setUpWithError() throws {
        root = try DocumentDisk.job()
        settings = PrintLayoutSettings()
    }

    override func tearDownWithError() throws {
        if let root { DocumentDisk.clean(root) }
    }

    /// Only synthetic inputs. Red and blue occupy distinct locations so a
    /// crop or rotation regression can be detected independently of PDFKit text.
    private func input(_ count: Int, cropped: Bool = false, rotated: Bool = false) throws -> URL {
        let bytes = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for page in 1...count {
                context.beginPage()
                let c = context.cgContext
                c.setFillColor(UIColor.red.cgColor)
                c.fill(CGRect(x: 40, y: 100, width: 40, height: 40))
                c.setFillColor(UIColor.blue.cgColor)
                c.fill(CGRect(x: 0, y: 0, width: 240, height: 60))
                let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 15)]
                ("PRIVATE" as NSString).draw(at: CGPoint(x: 16, y: 16), withAttributes: attrs)
                (("PAGE" + String(page)) as NSString).draw(at: CGPoint(x: 45, y: 200), withAttributes: attrs)
            }
        }
        let url = root.appending(path: UUID().uuidString + ".pdf")
        if !cropped && !rotated {
            try bytes.write(to: url)
            return url
        }
        let doc = try XCTUnwrap(PDFDocument(data: bytes))
        for index in 0..<count {
            let page = try XCTUnwrap(doc.page(at: index))
            if cropped { page.setBounds(CGRect(x: 20, y: 40, width: 180, height: 240), for: .cropBox) }
            if rotated { page.rotation = (index % 4) * 90 }
        }
        guard doc.write(to: url) else { throw DocumentIssue.write }
        return url
    }

    private func run(_ tool: DocumentTool, _ files: [URL]) throws -> DocumentProduct {
        var step = DocumentStep(tool: tool)
        step.layout = settings
        let progress = Progress(totalUnitCount: 1)
        let product = try PrintLayoutEngine.run(files, step: step, in: root, progress: progress)
        XCTAssertEqual(progress.fractionCompleted, 1, accuracy: 0.0001)
        for file in product.files { try DocumentDisk.verify(file) }
        return product
    }

    private func open(_ product: DocumentProduct, index: Int = 0) throws -> PDFDocument {
        let file = try XCTUnwrap(product.files.dropFirst(index).first)
        return try XCTUnwrap(PDFDocument(url: file))
    }

    private func text(_ doc: PDFDocument, _ page: Int) throws -> String {
        let value = try XCTUnwrap(doc.page(at: page))
        return (value.string ?? "").filter { !$0.isWhitespace }
    }

    private func pixel(_ doc: PDFDocument, _ page: Int, x: CGFloat, y: CGFloat) throws -> [UInt8] {
        let ref = try XCTUnwrap(doc.page(at: page)?.pageRef)
        let image = try XCTUnwrap(PDFRaster.png.render(ref))
        let size = ref.getBoxRect(.mediaBox).size
        let region = CGRect(x: x * CGFloat(image.width) / size.width - 1,
                            y: y * CGFloat(image.height) / size.height - 1, width: 3, height: 3)
        let sample = try XCTUnwrap(image.cropping(to: region))
        let buffer = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue))
        buffer.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = try XCTUnwrap(buffer.data)
        return withExtendedLifetime(buffer) { Array(UnsafeRawBufferPointer(start: data, count: 3)) }
    }

    func testBlankInsertionAndRecipeRoundTrip() throws {
        settings.insertion = .before
        settings.page = 2
        settings.blankCount = 2
        var step = DocumentStep(tool: .insertBlank)
        step.layout = settings
        let decoded = try JSONDecoder().decode(DocumentStep.self, from: JSONEncoder().encode(step))
        XCTAssertEqual(decoded.layout, settings)
        let legacy = try JSONDecoder().decode(DocumentStep.self, from: Data(#"{"tool":"crop"}"#.utf8))
        XCTAssertEqual(legacy.layout, PrintLayoutSettings())
        let file = try input(3)
        let original = try Data(contentsOf: file)
        let doc = try open(run(.insertBlank, [file]))
        XCTAssertEqual(doc.pageCount, 5)
        XCTAssertTrue(try text(doc, 0).contains("PAGE1"))
        XCTAssertEqual(try text(doc, 1), "")
        XCTAssertEqual(try text(doc, 2), "")
        XCTAssertEqual(doc.page(at: 1)?.bounds(for: .mediaBox), bounds)
        XCTAssertTrue(try text(doc, 3).contains("PAGE2"))
        XCTAssertTrue(try text(doc, 4).contains("PAGE3"))
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    func testRunningTitlesDoNotReplaceBodyOrNumberTheCover() throws {
        settings.skipCover = true
        settings.header = "REPORT {page}"
        settings.footer = "{page} / {pages}"
        let file = try input(3)
        let doc = try open(run(.runningTitle, [file]))
        XCTAssertFalse(try text(doc, 0).contains("REPORT"))
        for i in 1...2 {
            let value = try text(doc, i)
            XCTAssertTrue(value.contains("REPORT\(i + 1)"))
            XCTAssertTrue(value.contains("PAGE\(i + 1)"))
            XCTAssertTrue(value.contains("\(i + 1)/3"))
        }
        settings.header = String(repeating: "W", count: 80)
        XCTAssertThrowsError(try run(.runningTitle, [file]))
    }

    func testTwoUpTailAndUniformPaperAreSelectableAndSeparatePerInput() throws {
        settings.paper = .letter
        settings.borders = true
        let first = try input(3), second = try input(1)
        let product = try run(.nUp, [first, second])
        XCTAssertEqual(product.files.count, 2)
        let two = try open(product)
        XCTAssertEqual(two.pageCount, 2)
        XCTAssertEqual(two.page(at: 0)?.bounds(for: .mediaBox).size, CGSize(width: 792, height: 612))
        XCTAssertTrue(try text(two, 0).contains("PAGE1"))
        XCTAssertTrue(try text(two, 0).contains("PAGE2"))
        XCTAssertTrue(try text(two, 1).contains("PAGE3"))
        XCTAssertFalse(try text(two, 1).contains("PAGE1"))
        XCTAssertEqual(try open(product, index: 1).pageCount, 1)
        settings.orientation = .portrait
        let uniform = try open(run(.uniformPaper, [first]))
        XCTAssertEqual(uniform.pageCount, 3)
        for index in 0..<3 {
            XCTAssertEqual(uniform.page(at: index)?.bounds(for: .mediaBox).size, CGSize(width: 612, height: 792))
            XCTAssertTrue(try text(uniform, index).contains("PAGE\(index + 1)"))
        }
    }

    func testParityNeverIncludesOppositePagesOrAnEmptyFile() throws {
        settings.reverseEven = true
        let result = try run(.oddEven, [input(5), input(1)])
        XCTAssertEqual(result.files.count, 3)
        XCTAssertNotNil(result.notice)
        let odd = try open(result), even = try open(result, index: 1)
        XCTAssertEqual(odd.pageCount, 3)
        XCTAssertEqual(even.pageCount, 2)
        for (i, label) in [1, 3, 5].enumerated() { XCTAssertTrue(try text(odd, i).contains("PAGE\(label)")) }
        for (i, label) in [4, 2].enumerated() { XCTAssertTrue(try text(even, i).contains("PAGE\(label)")) }
        XCTAssertFalse((odd.string ?? "").contains("PAGE2"))
        XCTAssertFalse((even.string ?? "").contains("PAGE3"))
        settings.parity = .even
        let single = try input(1)
        XCTAssertThrowsError(try run(.oddEven, [single]))
    }

    func testVectorQuarterTurnsRetainSelectableBodyAndReadUpright() throws {
        let file = try input(4, rotated: true)
        let result = try run(.insertBlank, [file])
        let doc = try open(result)
        let centers = [CGPoint(x: 60, y: 120), CGPoint(x: 240, y: 60),
                       CGPoint(x: 180, y: 240), CGPoint(x: 120, y: 180)]
        for (i, center) in centers.enumerated() {
            XCTAssertTrue(try text(doc, i).contains("PAGE\(i + 1)"))
            let color = try pixel(doc, i, x: center.x, y: center.y)
            XCTAssertGreaterThan(color[0], 220)
            XCTAssertLessThan(color[1], 30)
            XCTAssertLessThan(color[2], 30)
        }
        settings.imageOnly = true
        settings.footer = "Printed"
        let printed = try open(run(.runningTitle, [file]))
        for i in centers.indices { XCTAssertEqual(try text(printed, i), "Printed") }
    }

    func testCropsAndAllQuarterTurnsOnlyEmbedVisiblePixels() throws {
        let file = try input(4, cropped: true, rotated: true)
        let result = try run(.insertBlank, [file])
        XCTAssertNotNil(result.notice)
        let doc = try open(result)
        XCTAssertEqual(doc.pageCount, 5)
        XCTAssertTrue((doc.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        // Relative to the crop, the red square starts at (20, 20) in
        // top-left coordinates. Probe the expected center after each turn.
        let centers = [CGPoint(x: 40, y: 40), CGPoint(x: 200, y: 40),
                       CGPoint(x: 140, y: 200), CGPoint(x: 40, y: 140)]
        for (i, center) in centers.enumerated() {
            let size = i % 2 == 0 ? CGSize(width: 180, height: 240) : CGSize(width: 240, height: 180)
            XCTAssertEqual(doc.page(at: i)?.bounds(for: .mediaBox).size, size)
            let rgb = try pixel(doc, i, x: center.x, y: center.y)
            XCTAssertGreaterThan(rgb[0], 220)
            XCTAssertLessThan(rgb[1], 30)
            XCTAssertLessThan(rgb[2], 30)
        }
        XCTAssertEqual(doc.page(at: 4)?.bounds(for: .mediaBox).size, CGSize(width: 240, height: 180))
    }

    func testMonochromeUsesNeutralGrayAndAppliesBinaryThreshold() throws {
        let file = try input(1)
        let gray = try open(run(.monochrome, [file]))
        XCTAssertEqual(try text(gray, 0), "")
        let rgb = try pixel(gray, 0, x: 60, y: 120)
        XCTAssertLessThanOrEqual(Int(try XCTUnwrap(rgb.max())) - Int(try XCTUnwrap(rgb.min())), 3)
        XCTAssertTrue((10...245).contains(Int(rgb[0])))
        settings.tone = .binary
        settings.threshold = 254
        let dark = try open(run(.monochrome, [file]))
        XCTAssertTrue(try pixel(dark, 0, x: 60, y: 120).allSatisfy { $0 < 5 })
        settings.threshold = 1
        let light = try open(run(.monochrome, [file]))
        XCTAssertTrue(try pixel(light, 0, x: 60, y: 120).allSatisfy { $0 > 250 })
    }

    func testEvenAnAnnotationOnAnUnselectedPageStopsExport() throws {
        let source = try XCTUnwrap(PDFDocument(url: input(2)))
        let page = try XCTUnwrap(source.page(at: 1))
        page.addAnnotation(PDFAnnotation(bounds: CGRect(x: 20, y: 60, width: 90, height: 18),
                                         forType: .square, withProperties: nil))
        let file = root.appending(path: "annotation.pdf")
        XCTAssertTrue(source.write(to: file))
        settings.parity = .odd
        XCTAssertThrowsError(try run(.oddEven, [file]))
    }

    func testFailureAndCancellationLeaveTheWholeBatchUnpublished() throws {
        let file = try input(2)
        let annotated = try XCTUnwrap(Bundle(for: PrintLayoutDocumentTests.self)
            .url(forResource: "annotated", withExtension: "pdf"))
        let folder = try DocumentDisk.directory(root.appending(path: "stage"))
        let sibling = folder.appending(path: "existing.pdf")
        try FileManager.default.copyItem(at: file, to: sibling)
        let original = try Data(contentsOf: sibling)
        for tool in [DocumentTool.insertBlank, .runningTitle, .nUp, .uniformPaper, .monochrome, .oddEven] {
            var step = DocumentStep(tool: tool)
            step.layout.header = "Test"
            let progress = Progress(totalUnitCount: 1)
            XCTAssertThrowsError(try PrintLayoutEngine.run([file, annotated], step: step, in: folder, progress: progress))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["existing.pdf"])
            progress.cancel()
            XCTAssertThrowsError(try PrintLayoutEngine.run([file], step: step, in: folder, progress: progress)) {
                XCTAssertTrue($0 is CancellationError)
            }
        }
        XCTAssertEqual(try Data(contentsOf: sibling), original)
    }
}
#endif
