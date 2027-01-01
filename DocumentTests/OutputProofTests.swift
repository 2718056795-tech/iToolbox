#if targetEnvironment(simulator)
import ImageIO
import UIKit
import XCTest

@testable import iToolbox

/// Render the same source through the document and file-tab entry points. The
/// resulting files are decoded again by independent tools outside of PDFKit.
final class OutputProofTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws { root = try DocumentDisk.job() }
    override func tearDownWithError() throws { if let root { DocumentDisk.clean(root) } }

    private func sample(_ folder: String, words: [String]) throws -> URL {
        let dir = try DocumentDisk.directory(root.appending(path: folder))
        let file = dir.appending(path: "pages.pdf")
        let rect = CGRect(x: 0, y: 0, width: 240, height: 360)
        try UIGraphicsPDFRenderer(bounds: rect).writePDF(to: file) { renderer in
            for word in words {
                renderer.beginPage()
                let context = renderer.cgContext
                context.setFillColor(UIColor.red.cgColor)
                context.fill(CGRect(x: 20, y: 40, width: 200, height: 50))
                context.setFillColor(UIColor.blue.cgColor)
                context.fill(CGRect(x: 20, y: 270, width: 200, height: 50))
                (word as NSString).draw(at: CGPoint(x: 40, y: 156),
                                        withAttributes: [.font: UIFont.systemFont(ofSize: 25),
                                                         .foregroundColor: UIColor.black])
            }
        }
        return file
    }

    private func retainProof(_ url: URL, as name: String) throws {
        let copy = XCTAttachment(data: try Data(contentsOf: url), uniformTypeIdentifier: "public.data")
        copy.name = "proof--" + name + "--"
        copy.lifetime = .keepAlways
        add(copy)
    }

    func testAllLayoutOutputsThroughWorkflowNode() async throws {
        let input = try sample("layout", words: ["ALPHA", "BRAVO", "CHARLIE"])
        let bytes = try Data(contentsOf: input)
        var layout = PrintLayoutSettings()
        layout.insertion = .before
        layout.page = 2
        layout.header = "ITB-HEAD"
        layout.footer = "FOOT {page} / {pages}"
        let operations: [(DocumentTool, [String])] = [
            (.insertBlank, ["blank"]), (.runningTitle, ["titles"]), (.nUp, ["two"]),
            (.uniformPaper, ["a4"]), (.monochrome, ["gray"]), (.monochrome, ["binary"]),
            (.oddEven, ["odd", "even"])
        ]
        for (tool, labels) in operations {
            layout.tone = labels.first == "binary" ? .binary : .grayscale
            var step = DocumentStep(tool: tool)
            step.layout = layout
            let progress = Progress(totalUnitCount: 1)
            let result = try await step.run([input], in: root, progress: progress)
            XCTAssertEqual(result.files.count, labels.count)
            XCTAssertEqual(progress.fractionCompleted, 1, accuracy: 0.0001)
            for (file, label) in zip(result.files, labels) {
                try retainProof(file, as: "print-" + label + ".pdf")
            }
        }
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }

    func testFileTabReusesOriginalSelectionForAllFormatsAndRepeatedNames() async throws {
        let first = try sample("in1", words: ["ALPHA", "BRAVO"])
        let second = try sample("in2", words: ["CHARLIE"])
        let urls = [first, second]
        let originals = try urls.map { try Data(contentsOf: $0) }
        let inputs = try urls.map { try MediaFile($0) }
        let folder = try DocumentDisk.directory(root.appending(path: "outputs"))
        var all = Set<URL>()
        for format in [DocumentTool.png, .jpg, .long] {
            let progress = Progress(totalUnitCount: 1)
            let output = try await MediaProcessor.run(.fromPDF, inputs, nil, "", folder,
                                                      progress: progress, pdfFormat: format)
            XCTAssertEqual(output.count, format == .long ? 2 : 3)
            XCTAssertEqual(progress.fractionCompleted, 1, accuracy: 0.0001)
            XCTAssertEqual(Set(output.map(\.lastPathComponent)).count, output.count)
            for (index, file) in output.enumerated() {
                XCTAssertTrue(all.insert(file).inserted)
                XCTAssertEqual(file.pathExtension, format == .jpg ? "jpg" : "png")
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
                XCTAssertNotNil(CGImageSourceCreateImageAtIndex(source, 0, nil))
                try retainProof(file, as: "batch-\(format.rawValue)-\(index).\(file.pathExtension)")
            }
        }
        for url in all { try DocumentDisk.verify(url) }
        let empty = try DocumentDisk.directory(root.appending(path: "failure"))
        let cancel = Progress(totalUnitCount: 1)
        cancel.cancel()
        do {
            _ = try await MediaProcessor.run(.fromPDF, inputs, nil, "", empty, progress: cancel, pdfFormat: .jpg)
            XCTFail("Cancelled conversion succeeded")
        } catch is CancellationError {}
        let damaged = root.appending(path: "damaged.pdf")
        try Data("broken".utf8).write(to: damaged)
        do {
            _ = try await MediaProcessor.run(.fromPDF, inputs + [try MediaFile(damaged)], nil, "", empty)
            XCTFail("Partial batch should never be returned")
        } catch { XCTAssertFalse(error is CancellationError) }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: empty.path).isEmpty)
        XCTAssertEqual(try urls.map { try Data(contentsOf: $0) }, originals)
    }
}
#endif
