#if canImport(iToolbox) && targetEnvironment(simulator)
import UIKit
import XCTest
@testable import iToolbox

final class PhotoStagingTests: XCTestCase {
    private var progress: Progress { Progress(totalUnitCount: 1) }

    private func folder() throws -> URL {
        let url = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(url) }
        return url
    }

    private func image(in folder: URL) throws -> URL {
        let url = folder.appending(path: "source.png")
        let image = Imaging.canvas(CGSize(width: 1080, height: 540)) { _ in
            ("INVOICE 2026" as NSString).draw(at: CGPoint(x: 110, y: 180), withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: 110), .foregroundColor: UIColor.black
            ])
        }
        try XCTUnwrap(image.pngData()).write(to: url)
        return url
    }

    func testCardsAndOCRKeepExistingNamesAndBytes() async throws {
        let root = try folder()
        let input = try image(in: root)
        let names = ["A4.pdf", "A4.png", "OCR.txt"]
        for name in names { try Data(name.utf8).write(to: root.appending(path: name)) }
        let cards = try await DocumentStep(tool: .cards).run([input, input], in: root, progress: progress)
        let text = try await DocumentStep(tool: .ocr).run([input], in: root, progress: progress)
        let outputs = cards.files + text.files
        XCTAssertEqual(outputs.map(\.lastPathComponent), ["A4 (2).pdf", "A4 (2).png", "OCR (2).txt"])
        for file in outputs { try DocumentDisk.verify(file) }
        for name in names {
            XCTAssertEqual(try Data(contentsOf: root.appending(path: name)), Data(name.utf8))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 7)
    }

    func testCompositionCleansOnlyItsIntermediateScans() async throws {
        let root = try folder()
        let input = try image(in: root)
        let filter = try await DocumentStep(tool: .filter).run([input], in: root, progress: progress)
        let saved = try XCTUnwrap(filter.files.first)
        let original = try Data(contentsOf: saved)
        let product = try await DocumentStep(tool: .compose, style: .enhance)
            .run([saved], in: root, progress: progress)
        let pdf = try XCTUnwrap(product.files.first)
        try DocumentDisk.verify(pdf, pages: 1)
        XCTAssertEqual(try Data(contentsOf: saved), original)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: root.path)),
                       [input.lastPathComponent, saved.lastPathComponent, pdf.lastPathComponent])
    }

    func testSecondMoveFailureRollsBackOnlyNewOutput() throws {
        let root = try folder()
        let saved = root.appending(path: "A4.pdf")
        try Data("saved".utf8).write(to: saved)
        XCTAssertThrowsError(try PhotoEngine.stagedOutputs(in: root, progress: progress) { stage in
            let first = stage.appending(path: "A4.pdf")
            try Data("new".utf8).write(to: first)
            return [first, stage.appending(path: "missing.png")]
        })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["A4.pdf"])
        XCTAssertEqual(try Data(contentsOf: saved), Data("saved".utf8))
    }
}
#endif
