#if canImport(iToolbox) && os(iOS)
import PDFKit
import UIKit
import XCTest
@testable import iToolbox

final class PageVisibilityTests: XCTestCase {
    private func fixture() throws -> URL {
        let folder = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(folder) }
        let file = folder.appending(path: "visibility.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 240, height: 160)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { renderer in
            for text in ["VISIBLE", "SECRET"] {
                renderer.beginPage()
                (text as NSString).draw(at: CGPoint(x: 32, y: 68), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 18), .foregroundColor: UIColor.black
                ])
            }
        }
        let document = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(document.page(at: 1))
        let mask = PDFAnnotation(bounds: CGRect(x: 20, y: 52, width: 200, height: 56),
                                 forType: .square, withProperties: nil)
        mask.color = .black
        mask.interiorColor = .black
        page.addAnnotation(mask)
        XCTAssertTrue(document.write(to: file))
        // The mask must survive saving while the underlying text remains
        // present in the page stream that an unguarded raster would draw.
        let reopened = try XCTUnwrap(PDFDocument(url: file))
        let masked = try XCTUnwrap(reopened.page(at: 1))
        XCTAssertFalse(masked.annotations.isEmpty)
        XCTAssertTrue(masked.string?.contains("SECRET") == true)
        return file
    }

    func testGridAndWorkspacePreviewRefuseOnlyTheMaskedPage() async throws {
        let file = try fixture()
        let visible = PDFLeaf(file: file, name: file.lastPathComponent, index: 0)
        let masked = PDFLeaf(file: file, name: file.lastPathComponent, index: 1)
        for renderer in [PDFPageRenderer.thumbnails, PDFPageRenderer.preview] {
            do {
                _ = try await renderer.render(masked)
                XCTFail("A raw preview would reveal the text behind the annotation")
            } catch PDFProcessor.Failure.covered(let page) {
                XCTAssertEqual(page, 2)
            }
            let image = try await renderer.render(visible)
            XCTAssertGreaterThan(image.width, 0)
            XCTAssertGreaterThan(image.height, 0)
        }
    }

    func testCancelledRenderStopsBeforeReadingThePage() async throws {
        let file = try fixture()
        let leaf = PDFLeaf(file: file, name: file.lastPathComponent, index: 1)
        for renderer in [PDFPageRenderer.thumbnails, PDFPageRenderer.preview] {
            let render = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                _ = try await renderer.render(leaf)
            }
            do {
                try await render.value
                XCTFail("Cancelled render unexpectedly succeeded")
            } catch is CancellationError {
                // Cancellation takes precedence over the protected-page error.
            }
        }
    }
}
#endif
