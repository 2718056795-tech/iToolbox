import ImageIO
import PDFKit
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
        XCTAssertThrowsError(try ImageFileSource.documentPages([gif], limit: 500))
        XCTAssertEqual(try Imaging.decode(gif, edge: 96).size, size)
        let results = try await MediaProcessor.run(.png, [try MediaFile(gif)], nil, "", root)
        let result = try XCTUnwrap(results.first)
        XCTAssertEqual(try Imaging.decode(result, edge: 96).size, size)
    }

    private func tiff() throws -> URL {
        let file = root.appending(path: "two.tiff")
        let type = UTType.tiff.identifier as CFString
        let encoder = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, type, 2, nil))
        let size = CGSize(width: 900, height: 960)
        for (text, color) in [("ALPHA", UIColor.red), ("BRAVO", UIColor.blue)] {
            let image = Imaging.canvas(size) { context in
                context.setFillColor(color.cgColor)
                context.fill(CGRect(x: 0, y: 0, width: 900, height: 240))
                (text as NSString).draw(at: CGPoint(x: 200, y: 480), withAttributes: [
                    .font: UIFont.boldSystemFont(ofSize: 110), .foregroundColor: UIColor.black
                ])
            }
            CGImageDestinationAddImage(encoder, try XCTUnwrap(image.cgImage), nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(encoder))
        return file
    }

    private func retain(_ file: URL, as name: String) throws {
        let copy = XCTAttachment(data: try Data(contentsOf: file), uniformTypeIdentifier: "public.data")
        copy.name = "proof--" + name + "--"
        copy.lifetime = .keepAlways
        add(copy)
    }

    func testMultiPageTIFFThroughQuickExportComposerAndOCR() async throws {
        let source = try tiff()
        let before = try Data(contentsOf: source)
        let pages = try ImageFileSource.documentPages([source], limit: 2)
        XCTAssertEqual(pages.map(\.index), [0, 1])
        XCTAssertThrowsError(try ImageFileSource.documentPages([source], limit: 1))
        let visible = try DocumentDisk.directory(root.appending(path: "exports"))
        let quick = try await MediaProcessor.run(.toPDF, [try MediaFile(source)], nil, "", visible)
        let product = try await DocumentStep(tool: .compose, target: 500_000)
            .run([source], in: visible, progress: Progress(totalUnitCount: 1))
        for (name, files) in [("tiff-quick.pdf", quick), ("tiff-arranged.pdf", product.files)] {
            let url = try XCTUnwrap(files.first)
            XCTAssertEqual(try XCTUnwrap(PDFDocument(url: url)).pageCount, 2)
            try retain(url, as: name)
        }
        let workflow = Recipe(name: "Batch", steps: [.init(tool: .filter), .init(tool: .ocr)])
        let output = try await workflow.run([source], folder: visible, progress: Progress(totalUnitCount: 1))
        let result = try XCTUnwrap(output.files.first)
        let batch = try await ImageTextBatch.recognize(source)
        for text in [batch, try String(contentsOf: result, encoding: .utf8)] {
            let body = text.uppercased().filter(\.isLetter)
            let first = try XCTUnwrap(body.range(of: "ALPHA"))
            let second = try XCTUnwrap(body.range(of: "BRAVO"))
            XCTAssertLessThan(first.lowerBound, second.lowerBound)
        }
        try retain(result, as: "tiff-ocr.txt")
        XCTAssertEqual(try Data(contentsOf: source), before)
    }

    func testExpansionHonorsFileOrderAndKeepsExistingDestinationWhenCancelled() throws {
        let source = try tiff()
        let png = root.appending(path: "head.png")
        try XCTUnwrap(Imaging.canvas(CGSize(width: 20, height: 16)) { _ in }.pngData()).write(to: png)
        let expansion = try ImageFileSource.documentPages([png, source, png], limit: 4)
        XCTAssertEqual(expansion.map(\.file), [png, source, source, png])
        XCTAssertEqual(expansion.map(\.index), [0, 0, 1, 0])
        XCTAssertThrowsError(try ImageFileSource.documentPages([png, source, png], limit: 3))
        let existing = root.appending(path: "Image-0.pdf")
        let bytes = Data([8, 9, 10])
        try bytes.write(to: existing)
        let progress = Progress(totalUnitCount: 1)
        progress.cancel()
        XCTAssertThrowsError(try Imaging.compose([png, source], paper: .a4, horizontal: false,
                                                 target: 0, folder: root, progress: progress)) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(try Data(contentsOf: existing), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(),
                       ["Image-0.pdf", "head.png", "two.tiff"])
    }
}
