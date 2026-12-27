#if targetEnvironment(simulator)
import PDFKit
import UIKit
import XCTest

@testable import iToolbox

final class PrintLayoutReadbackTests: XCTestCase {
    private var root: URL!
    private let bounds = CGRect(x: 0, y: 0, width: 300, height: 420)

    override func setUpWithError() throws { root = try DocumentDisk.job() }
    override func tearDownWithError() throws { if let root { DocumentDisk.clean(root) } }

    private func input(_ amounts: [String], rotated: Bool = false) throws -> PDFDocument {
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { renderer in
            for amount in amounts {
                renderer.beginPage()
                renderer.cgContext.setFillColor(UIColor.blue.cgColor)
                renderer.cgContext.fill(CGRect(x: 20, y: 30, width: 200, height: 130))
                (amount as NSString).draw(at: CGPoint(x: 44, y: 240), withAttributes: [.font: UIFont.systemFont(ofSize: 22)])
            }
        }
        let document = try XCTUnwrap(PDFDocument(data: data))
        if rotated {
            for index in amounts.indices {
                let page = try XCTUnwrap(document.page(at: index))
                page.rotation = 90 * (index % 4)
            }
        }
        return document
    }

    func testAllGridSizesRetainAmountsAcrossRotatedCellsAndTail() throws {
        let values = ["17.25", "44.00", "37.25", "101.33", "0.50", "13.40", "89.10"]
        let source = root.appending(path: "amounts.pdf")
        XCTAssertTrue(try input(values, rotated: true).write(to: source))
        for count in PrintLayout.counts {
            var step = DocumentStep(tool: .nUp)
            step.layout.pagesPerSheet = count
            step.layout.byColumn = true
            let result = try PrintLayoutEngine.run([source], step: step, in: root, progress: Progress(totalUnitCount: 1))
            let output = try XCTUnwrap(PDFDocument(url: XCTUnwrap(result.files.first)))
            XCTAssertEqual(output.pageCount, (values.count + count - 1) / count)
            for (index, amount) in values.enumerated() {
                let text = try XCTUnwrap(output.page(at: index / count)?.string).filter { !$0.isWhitespace }
                XCTAssertTrue(text.contains(amount), "Lost \(amount) in \(count)-up")
            }
        }
    }

    func testReopenedImageSheetCannotBeReplacedByBlankPageOfSameSize() throws {
        let document = try input(["17.25"])
        let source = try PrintLayout.Source(media: bounds, crop: bounds, rotation: 0)
        let settings = PrintLayoutSettings()
        let plan = try PrintLayout.plan(.monochrome, pages: [bounds.size], settings: settings)
        let sheets = try XCTUnwrap(plan.first).sheets
        let renderer = PrintLayoutRenderer(document: document, sources: [source], settings: settings,
                                           monochrome: true, progress: Progress(totalUnitCount: 3))
        let output = root.appending(path: "gray.pdf")
        let proof = try renderer.write(sheets, to: output)
        try renderer.verify(sheets, at: output, against: proof)
        let blank = root.appending(path: "empty.pdf")
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: blank) { $0.beginPage() }
        XCTAssertThrowsError(try renderer.verify(sheets, at: blank, against: proof))
    }
}
#endif
