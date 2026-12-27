import PDFKit
import UIKit
import XCTest

@testable import iToolbox

final class TableVisibilityTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws { root = try DocumentDisk.job() }
    override func tearDownWithError() throws { if let root { DocumentDisk.clean(root) } }

    // The same scanned cells appear on both pages. Only the first has a mask.
    private func fixture() throws -> URL {
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 180)
        let scan = Imaging.canvas(bounds.size) { context in
            context.setStrokeColor(UIColor.black.cgColor)
            for row in 0..<2 {
                for column in 0..<2 {
                    let cell = CGRect(x: 20 + 140 * CGFloat(column), y: 30 + 60 * CGFloat(row), width: 140, height: 60)
                    context.stroke(cell)
                    let value = String(100 + 2 * row + column) as NSString
                    value.draw(at: CGPoint(x: cell.minX + 10, y: cell.minY + 10),
                               withAttributes: [.font: UIFont.systemFont(ofSize: 20), .foregroundColor: UIColor.black])
                }
            }
        }
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for _ in 0..<2 {
                context.beginPage()
                scan.draw(in: bounds)
            }
        }
        let document = try XCTUnwrap(PDFDocument(data: data))
        let mask = PDFAnnotation(bounds: CGRect(x: 160, y: 90, width: 140, height: 60),
                                 forType: .square, withProperties: nil)
        mask.interiorColor = .black
        mask.shouldDisplay = true
        mask.shouldPrint = false
        try XCTUnwrap(document.page(at: 0)).addAnnotation(mask)
        try XCTUnwrap(document.page(at: 1)).setBounds(bounds.insetBy(dx: 10, dy: 10), for: .cropBox)
        let url = root.appending(path: "scans.pdf")
        XCTAssertTrue(document.write(to: url))
        return url
    }

    func testCoveredPageCannotReachPreviewRecognitionOrBatchReview() async throws {
        let url = try fixture()
        let reader = TableReader()
        let sources = try await reader.inputs(for: url, format: .pdf)
        let first = try XCTUnwrap(sources.first)
        do {
            _ = try await reader.preview(first)
            XCTFail("Review displayed the base page under the mask")
        } catch PDFProcessor.Failure.covered(let number) {
            XCTAssertEqual(number, 1)
        }
        let leaf = PDFLeaf(file: url, name: url.lastPathComponent, index: 0, rotation: 90)
        do {
            _ = try await reader.read(.page(leaf, number: 7))
            XCTFail("Workspace recognition accepted a covered cell")
        } catch PDFProcessor.Failure.covered(let number) {
            XCTAssertEqual(number, 7)
        }
        let output = try DocumentDisk.directory(root.appending(path: "output"))
        do {
            _ = try await DocumentStep(tool: .table).run([url], in: output, progress: Progress(totalUnitCount: 1))
            XCTFail("A covered scan reached batch review")
        } catch PDFProcessor.Failure.covered(let number) {
            XCTAssertEqual(number, 1)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
    }

    func testCroppedScanOnAnotherPageCanStillBeRotatedAndPreviewed() async throws {
        let url = try fixture()
        let leaf = PDFLeaf(file: url, name: url.lastPathComponent, index: 1, rotation: 90)
        let image = try await TableReader().preview(.page(leaf, number: 2))
        XCTAssertGreaterThan(image.height, image.width)
        XCTAssertEqual(Double(image.width) / Double(image.height), 160.0 / 300.0, accuracy: 0.01)
    }

    func testImageDecoderAcceptsPNGButCannotBypassPDFChecks() async throws {
        let reader = TableReader()
        let png = root.appending(path: "image.png")
        try XCTUnwrap(Imaging.canvas(CGSize(width: 120, height: 80)) { _ in }.pngData()).write(to: png)
        let image = try await reader.preview(.image(png))
        XCTAssertGreaterThan(image.width, image.height)
        let disguised = root.appending(path: "disguised.png")
        try FileManager.default.copyItem(at: fixture(), to: disguised)
        do {
            _ = try await reader.preview(.image(disguised))
            XCTFail("ImageIO accepted a PDF as an image")
        } catch is MediaFailure {}
    }
}
