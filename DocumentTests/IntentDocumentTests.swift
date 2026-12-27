#if targetEnvironment(simulator)
import AppIntents
import PDFKit
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import iToolbox

final class IntentDocumentTests: XCTestCase {
    private func pdf(_ labels: [String]) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 320, height: 480)).pdfData { context in
            for label in labels {
                context.beginPage()
                (label as NSString).draw(at: CGPoint(x: 20, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 16)])
            }
        }
    }

    func testMergeThenExtractUsesTheReturnedFileInSelectionOrder() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let source = folder.appending(path: "source.pdf")
        let original = pdf(["FIRST", "SECOND"])
        try original.write(to: source)
        let disk = IntentFile(fileURL: source, filename: "same.pdf", type: .pdf)
        let memory = IntentFile(data: pdf(["THIRD"]), filename: "same.pdf", type: .pdf)

        let merge = MergePDFsIntent()
        merge.files = [memory, disk, memory]
        let response = try await merge.perform()
        let result = try XCTUnwrap(response.value)
        XCTAssertEqual(result.type, .pdf)
        XCTAssertTrue(result.filename.hasSuffix(".pdf"))
        let reopened = try XCTUnwrap(PDFDocument(data: result.data))
        XCTAssertEqual(reopened.pageCount, 4)
        let labels = ["THIRD", "FIRST", "SECOND", "THIRD"]
        for (index, label) in labels.enumerated() {
            XCTAssertTrue(reopened.page(at: index)?.string?.contains(label) == true)
        }

        let extract = ExtractPDFTextIntent()
        extract.file = result
        let extracted = try await extract.perform()
        let text = try XCTUnwrap(extracted.value)
        XCTAssertEqual(text.type, .plainText)
        XCTAssertTrue(text.filename.hasSuffix(".txt"))
        let body = try XCTUnwrap(String(data: text.data, encoding: .utf8))
        XCTAssertEqual(body.split(whereSeparator: \.isWhitespace).map(String.init), labels)
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["source.pdf"])
    }

    func testExtractReadsBodyOfScanUnderNativeHeader() async throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let image = Imaging.canvas(CGSize(width: 640, height: 800)) { context in
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 640, height: 800))
            ("ALPINE RECEIPT" as NSString).draw(at: CGPoint(x: 42, y: 280), withAttributes: [
                .font: UIFont.systemFont(ofSize: 54, weight: .bold), .foregroundColor: UIColor.black
            ])
        }
        let url = root.appending(path: "scan.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 400)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: url) { context in
            context.beginPage()
            image.draw(in: bounds)
        }
        let stage = try DocumentDisk.directory(root.appending(path: "title"))
        var step = DocumentStep(tool: .runningTitle)
        step.layout.header = "REFERENCE"
        let product = try PrintLayoutEngine.run([url], step: step, in: stage, progress: Progress(totalUnitCount: 1))
        let output = try XCTUnwrap(product.files.first)
        let doc = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertTrue(doc.string?.contains("REFERENCE") == true)
        XCTAssertFalse(try PDFTextVisibility.mayIndex(XCTUnwrap(doc.page(at: 0))))
        let intent = ExtractPDFTextIntent()
        intent.file = IntentFile(fileURL: output, type: .pdf)
        let result = try await intent.perform()
        let text = try XCTUnwrap(String(data: XCTUnwrap(result.value).data, encoding: .utf8))
        XCTAssertTrue(text.localizedCaseInsensitiveContains("ALPINE"))
        XCTAssertTrue(text.localizedCaseInsensitiveContains("RECEIPT"))
    }

    func testStillImagesBecomeDistinctA4Pages() async throws {
        let bounds = CGRect(x: 0, y: 0, width: 60, height: 90)
        let files = [UIColor.red, UIColor.blue].map { color in
            let bytes = UIGraphicsImageRenderer(bounds: bounds).pngData { context in
                context.cgContext.setFillColor(color.cgColor)
                context.cgContext.fill(bounds)
            }
            return IntentFile(data: bytes, filename: "same.png", type: .png)
        }
        let action = ImagesToPDFIntent()
        action.images = files
        let response = try await action.perform()
        let result = try XCTUnwrap(response.value)
        XCTAssertEqual(result.type, .pdf)
        let document = try XCTUnwrap(PDFDocument(data: result.data))
        XCTAssertEqual(document.pageCount, 2)
        for index in 0..<2 {
            let page = try XCTUnwrap(document.page(at: index)?.pageRef)
            let box = page.getBoxRect(.mediaBox)
            XCTAssertEqual(box.width, 595.28, accuracy: 0.5)
            XCTAssertEqual(box.height, 841.89, accuracy: 0.5)
            let raster = try XCTUnwrap(PDFRaster.thumbnail.render(page))
            let sample = try XCTUnwrap(CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            sample.draw(raster, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let components = try XCTUnwrap(sample.data).assumingMemoryBound(to: UInt8.self)
            XCTAssertGreaterThan(components[index == 0 ? 0 : 2], 200)
            XCTAssertLessThan(components[index == 0 ? 2 : 0], 60)
        }
    }

    func testRejectsBadCountsTypesAndPageLimits() async throws {
        let small = IntentFile(data: pdf(["ITEM"]), filename: "item.pdf", type: .pdf)
        let invalid = IntentFile(data: Data("not a PDF".utf8), filename: "item.pdf", type: .pdf)
        let tooMany = IntentFile(data: pdf(Array(repeating: "PAGE", count: 11)), filename: "pages.pdf", type: .pdf)
        let cases: [(DocumentIntentWorker.Operation, [IntentFile])] = [
            (.merge, []), (.merge, [small]), (.merge, [small, invalid]), (.merge, Array(repeating: small, count: 11)),
            (.merge, Array(repeating: tooMany, count: 10)), (.text, [tooMany]), (.text, [invalid]),
            (.images, []), (.images, [small]), (.images, [invalid])
        ]
        for (operation, files) in cases {
            do {
                _ = try await DocumentIntentWorker.shared.run(operation, files: files)
                XCTFail("Unexpected output for \(operation), \(files.count) inputs")
            } catch is DocumentIssue {}
        }
    }

    func testCumulativeBudgetAndUnsafeSourceDoNotPublishOrChangeInputs() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let source = folder.appending(path: "source.pdf")
        let link = folder.appending(path: "link.pdf")
        let original = pdf(["PRIVATE"])
        try original.write(to: source)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        let stage = try DocumentHandoff()
        XCTAssertThrowsError(try stage.snapshot(link, pdf: true))
        XCTAssertThrowsError(try stage.snapshot(source, pdf: true, remaining: original.count - 1))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: stage.folder.path), [])

        let large = folder.appending(path: "large.pdf")
        try Data().write(to: large)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(DocumentIntentWorker.byteLimit))
        try handle.close()
        do {
            _ = try await DocumentIntentWorker.shared.run(.merge, files: [
                IntentFile(fileURL: source, type: .pdf), IntentFile(fileURL: large, type: .pdf)
            ])
            XCTFail("Accepted more than the total byte budget")
        } catch let failure as DocumentIssue {
            XCTAssertEqual(failure.errorDescription, DocumentHandoff.tooLarge.errorDescription)
        }
        XCTAssertEqual(try Data(contentsOf: source), original)
    }

    func testLockedInputsFailWithoutReturningPartialFilesOrProviderPaths() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let url = folder.appending(path: "provider-unique-name.pdf")
        let input = pdf(["LOCKED"])
        let document = try XCTUnwrap(PDFDocument(data: input))
        XCTAssertTrue(document.write(to: url, withOptions: [.ownerPasswordOption: "owner", .userPasswordOption: "user"]))
        XCTAssertEqual(PDFDocument(url: url)?.isLocked, true)
        let locked = IntentFile(fileURL: url, type: .pdf)
        let plain = IntentFile(data: input, filename: "first.pdf", type: .pdf)
        let requests: [(DocumentIntentWorker.Operation, [IntentFile])] = [(.merge, [plain, locked]), (.text, [locked])]
        for (operation, inputs) in requests {
            do {
                _ = try await DocumentIntentWorker.shared.run(operation, files: inputs)
                XCTFail("Unexpected document access")
            } catch let issue as DocumentIssue {
                let message = try XCTUnwrap(issue.errorDescription)
                XCTAssertFalse(message.contains(url.lastPathComponent))
                XCTAssertFalse(message.contains(folder.path))
            }
        }
        XCTAssertEqual(PDFDocument(url: url)?.isLocked, true)
    }

    func testCancellationWinsOverInvalidInput() async throws {
        let request = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await DocumentIntentWorker.shared.run(.text, files: [])
        }
        do {
            _ = try await request.value
            XCTFail("Cancelled action returned a file")
        } catch is CancellationError {}
    }
}
#endif
