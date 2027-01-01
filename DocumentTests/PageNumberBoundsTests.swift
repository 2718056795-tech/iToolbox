#if targetEnvironment(simulator)
import PDFKit
import UIKit
import XCTest

@testable import iToolbox

final class PageNumberBoundsTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws { root = try DocumentDisk.job() }
    override func tearDownWithError() throws { if let root { DocumentDisk.clean(root) } }

    private func makePDF(smallPage: Int, rotated: Bool = false) throws -> URL {
        let bounds = CGRect(x: 0, y: 0, width: 240, height: 360)
        let bytes = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for marker in ["FIRST", "SECOND"] {
                context.beginPage()
                (marker as NSString).draw(at: CGPoint(x: 40, y: 80), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
            }
        }
        let document = try XCTUnwrap(PDFDocument(data: bytes))
        try XCTUnwrap(document.page(at: smallPage)).setBounds(CGRect(x: 0, y: 0, width: 240, height: 16), for: .cropBox)
        if rotated { try XCTUnwrap(document.page(at: 1)).rotation = 90 }
        let file = root.appending(path: "source.pdf")
        XCTAssertTrue(document.write(to: file))
        return file
    }

    func testLaterTinyCropFailsPreviewAndCannotPublishAPartlyNumberedFile() async throws {
        let input = try makePDF(smallPage: 1)
        let before = try Data(contentsOf: input)
        var options = PDFPageNumber.Options()
        options.format = .chineseTotal
        options.fontSize = 18
        do {
            _ = try await PDFPageNumberFile.preview(input, options: options)
            XCTFail("The first page fits but the second does not")
        } catch let failure as DocumentIssue {
            XCTAssertTrue(failure.localizedDescription.contains("2"))
        }
        let output = root.appending(path: "partial.pdf")
        XCTAssertThrowsError(try PDFPageNumberFile.stamp(input, options: options, to: output)) { failure in
            XCTAssertTrue(failure.localizedDescription.contains("2"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        XCTAssertEqual(try Data(contentsOf: input), before)
    }

    func testSkippedTinyCoverAndRotatedBodyUseTheSameVisibleLayout() async throws {
        let input = try makePDF(smallPage: 0, rotated: true)
        var options = PDFPageNumber.Options()
        options.skipCover = true
        options.corner = .bottomRight
        options.start = 197
        let preview = try await PDFPageNumberFile.preview(input, options: options)
        XCTAssertGreaterThan(preview.size.width, preview.size.height)
        let output = root.appending(path: "numbered.pdf")
        try PDFPageNumberFile.stamp(input, options: options, to: output)
        let result = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertEqual(result.pageCount, 2)
        let text = try XCTUnwrap(result.page(at: 1)?.string).filter { !$0.isWhitespace }
        XCTAssertTrue(text.contains("197/197"))
        XCTAssertFalse(result.page(at: 0)?.string?.contains("197") == true)
    }
}
#endif
