import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest

@testable import iToolbox

final class DisguisedImageTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws { root = try DocumentDisk.job() }
    override func tearDownWithError() throws { if let root { DocumentDisk.clean(root) } }

    func testPDFWithImageExtensionCannotReachDocumentDecoderOCRConversionOrCopy() async throws {
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 160)
        let pdf = UIGraphicsPDFRenderer(bounds: bounds).pdfData { renderer in
            renderer.beginPage()
            ("Synthetic PDF" as NSString).draw(at: CGPoint(x: 24, y: 50),
                                              withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
        }
        let output = try DocumentDisk.directory(root.appending(path: "output"))
        for ext in ["png", "jpg", "heic", "gif", "dng"] {
            let url = root.appending(path: "document." + ext)
            try pdf.write(to: url)
            XCTAssertNil(ImageFileSource.open(url), ext)
            XCTAssertThrowsError(try Imaging.decode(url, edge: 256), ext)
            do {
                _ = try await ImageTextBatch.recognize(url)
                XCTFail("OCR accepted a PDF with extension \(ext)")
            } catch ImportFailure.message(_) {}
            let file = try MediaFile(url)
            for job in [MediaJob.jpg, .imageSize] {
                do {
                    _ = try await MediaProcessor.run(job, [file], file.bytes + 1, "", output)
                    XCTFail("Media processing accepted a PDF with extension \(ext)")
                } catch is MediaFailure {}
            }
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
    }

    func testPNGAndAnimatedGIFRemainDecodable() async throws {
        let size = CGSize(width: 96, height: 48)
        let png = root.appending(path: "still.png")
        let frame = Imaging.canvas(size) { _ in }
        try XCTUnwrap(frame.pngData()).write(to: png)
        XCTAssertNotNil(ImageFileSource.open(png))
        XCTAssertEqual(try Imaging.decode(png, edge: 48).size.width, 48)

        let gif = root.appending(path: "animated.gif")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(gif as CFURL, UTType.gif.identifier as CFString,
                                                                         2, nil))
        let second = Imaging.canvas(size) { context in
            context.setFillColor(UIColor.black.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
        }
        for image in [frame, second] {
            CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let source = try XCTUnwrap(ImageFileSource.open(gif))
        XCTAssertEqual(CGImageSourceGetCount(source), 2)
        XCTAssertEqual(try Imaging.decode(gif, edge: 96).size, size)
        let results = try await MediaProcessor.run(.png, [try MediaFile(gif)], nil, "", root)
        let result = try XCTUnwrap(results.first)
        XCTAssertEqual(try Imaging.decode(result, edge: 96).size, size)
    }
}
