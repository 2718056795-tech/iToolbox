import PDFKit
import UIKit
import XCTest

@testable import iToolbox

final class PDFSlideExportTests: XCTestCase {
    private var root: URL!
    private var out: URL!

    override func setUpWithError() throws {
        root = try DocumentDisk.job()
        out = try DocumentDisk.directory(root.appending(path: "out"))
    }

    override func tearDownWithError() throws { if let root { DocumentDisk.clean(root) } }

    private func sample(_ name: String, mark: Bool = false) throws -> URL {
        let source = root.appending(path: name)
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 180)
        let pdf = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for i in 1...2 {
                context.beginPage()
                context.cgContext.setFillColor(UIColor.systemIndigo.cgColor)
                context.cgContext.fill(CGRect(x: 32, y: 30, width: 100, height: 24))
                ("第 \(i) 页 · alpha" as NSString).draw(at: CGPoint(x: 24, y: 64),
                                                       withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
            }
        }
        let book = try XCTUnwrap(PDFDocument(data: pdf))
        let page = try XCTUnwrap(book.page(at: 1))
        page.rotation = 90
        page.setBounds(CGRect(x: 15, y: 12, width: 280, height: 160), for: .cropBox)
        if mark {
            page.addAnnotation(PDFAnnotation(bounds: CGRect(x: 32, y: 22, width: 128, height: 24),
                                             forType: .square, withProperties: nil))
        }
        XCTAssertTrue(book.write(to: source))
        return source
    }

    func testReadsEveryJPEGAndRespectsCropRotationAndSourceName() async throws {
        let source = try sample("页面.pdf")
        let before = try Data(contentsOf: source)
        let progress = Progress(totalUnitCount: 1)
        var step = DocumentStep(tool: .slides)
        step.slideAspect = .wide
        let saved = try JSONEncoder().encode(step)
        let decoded = try JSONDecoder().decode(DocumentStep.self, from: saved)
        XCTAssertEqual(decoded.slideAspect, .wide)
        let result = try await decoded.run([source], in: out, progress: progress)
        XCTAssertEqual(result.files.map(\.lastPathComponent), ["页面.pptx"])
        XCTAssertEqual(progress.completedUnitCount, 3)
        XCTAssertEqual(progress.totalUnitCount, progress.completedUnitCount)
        let file = try XCTUnwrap(result.files.first)
        try PDFSlideExport.verify(file, pages: 2, progress: progress)
        XCTAssertThrowsError(try PDFSlideExport.verify(file, pages: 3, progress: progress))
        let zip = root.appending(path: "only-for-reading.zip")
        try FileManager.default.copyItem(at: file, to: zip)
        let parts = try ArchiveEngine.unpack([zip], into: root, progress: Progress(totalUnitCount: 1)).files
        let images = parts.filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertEqual(images.count, 2)
        for (index, image) in images.enumerated() {
            let cg = try XCTUnwrap(UIImage(contentsOfFile: image.path)?.cgImage)
            let ratio = Double(cg.width) / Double(cg.height)
            XCTAssertEqual(ratio, index == 0 ? 16.0 / 9.0 : 160.0 / 280.0, accuracy: 0.01)
            XCTAssertLessThanOrEqual(max(cg.width, cg.height), 2400)
        }
        XCTAssertEqual(try Data(contentsOf: source), before)
    }

    func testRefusesCoveredPageEvenWhenItIsInSecondPDFAfterAnotherDeck() throws {
        let source = try sample("first.pdf")
        let covered = try sample("covered.pdf", mark: true)
        let before = try Data(contentsOf: covered)
        XCTAssertThrowsError(try PDFSlideExport.run([source, covered], aspect: .firstPage,
                                                   in: out, progress: Progress(totalUnitCount: 1))) {
            XCTAssertEqual(($0 as? PDFImageExport.FileFailure)?.index, 1)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [])
        XCTAssertEqual(try Data(contentsOf: covered), before)
    }

    func testMultipleDecksAvoidCollisionAndDoNotAcceptAlteredBytes() throws {
        let source = try sample("原件.pdf")
        let progress = Progress(totalUnitCount: 1)
        let files = try PDFSlideExport.run([source, source], aspect: .standard, in: out, progress: progress)
        XCTAssertEqual(Set(files.map(\.lastPathComponent)).count, 2)
        let file = try XCTUnwrap(files.last)
        var bytes = try Data(contentsOf: file)
        let marker = try XCTUnwrap(bytes.range(of: Data([0xff, 0xd8, 0xff])))
        bytes[marker.lowerBound] = 0
        try bytes.write(to: file)
        XCTAssertThrowsError(try PDFSlideExport.verify(file, pages: 2, progress: progress))
    }

    func testCancelledEmptyAndDamagedInputsProduceNoFiles() throws {
        let cancelled = Progress(totalUnitCount: 1)
        let source = try sample("item.pdf")
        cancelled.cancel()
        XCTAssertThrowsError(try PDFSlideExport.run([source], aspect: .wide, in: out, progress: cancelled)) {
            XCTAssertTrue($0 is CancellationError)
        }
        let bad = root.appending(path: "bad.pdf")
        try Data().write(to: bad)
        let progress = Progress(totalUnitCount: 1)
        XCTAssertThrowsError(try PDFSlideExport.run([], aspect: .wide, in: out, progress: progress))
        XCTAssertThrowsError(try PDFSlideExport.run([source, bad], aspect: .wide, in: out, progress: progress)) {
            XCTAssertEqual(($0 as? PDFImageExport.FileFailure)?.index, 1)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [])
    }
}
