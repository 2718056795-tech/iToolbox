#if canImport(iToolbox) && os(iOS)
import PDFKit
import UIKit
import XCTest

@testable import iToolbox

final class RedactionTests: XCTestCase {
    private var progress: Progress { Progress(totalUnitCount: 1) }

    private func fixture(_ name: String, _ ext: String = "pdf") throws -> URL {
        try XCTUnwrap(Bundle(for: RedactionTests.self).url(forResource: name, withExtension: ext))
    }

    private func folder() throws -> URL {
        let url = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(url) }
        return url
    }

    @MainActor
    func testNumberReviewKeepsOnlyVisibleTextAndNeverChangesSource() async throws {
        let url = try folder().appending(path: "review.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 320, height: 240)
        let bytes = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for text in ["4111111111111111", "13100000000", ""] {
                context.beginPage()
                if !text.isEmpty {
                    (text as NSString).draw(at: CGPoint(x: 25, y: 25),
                        withAttributes: [.font: UIFont.systemFont(ofSize: 16), .foregroundColor: UIColor.black])
                }
            }
        }
        let pdf = try XCTUnwrap(PDFDocument(data: bytes))
        let cropped = try XCTUnwrap(pdf.page(at: 1))
        cropped.setBounds(CGRect(x: 0, y: 0, width: 100, height: 40), for: .cropBox)
        let original = try XCTUnwrap(pdf.dataRepresentation())
        try original.write(to: url)
        let report = try await RedactionNumberReview.inspect(url)
        XCTAssertEqual(report.checkedPages, 1)
        XCTAssertEqual(report.skipped, [2, 3])
        XCTAssertEqual(report.items.map(\.kind), [.card])
        let visible = try XCTUnwrap(report.items.first)
        XCTAssertFalse(visible.display.contains("4111111111111111"))
        XCTAssertEqual(try report.adding([visible.id], to: ""), "4111111111111111")
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testLimitAndMissingPhrasesCannotPublishPartialResults() throws {
        let input = try fixture("mask-limit")
        let keywords = try String(contentsOf: fixture("keywords", "txt"), encoding: .utf8)
        let doc = try XCTUnwrap(PDFDocument(url: input))
        let stage = try folder()
        let plan = try RedactionPlan(doc, text: "KEY-01\nmissing", progress: progress)
        XCTAssertEqual(plan.hits.map(\.count), [1, 0])
        for step in [
            DocumentStep(tool: .redact, text: keywords),
            DocumentStep(tool: .redact, text: "KEY-01\n" + String(repeating: "a", count: 81)),
            DocumentStep(tool: .redact, text: "KEY-01\nmissing"),
            DocumentStep(tool: .redact, text: "missing", redactManual: true),
            DocumentStep(tool: .redact, text: "KEY-01", redactManual: true, page: 2),
            DocumentStep(tool: .redact, text: "KEY-01", redactManual: true, redactX: 0.9, redactW: 0.3),
        ] {
            XCTAssertThrowsError(try PageEngine.redact(doc, step: step, to: stage.appending(path: "result.pdf"),
                                                      progress: progress))
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: stage.path).isEmpty)
        }
    }

    func testRotationFixtureHidesTargetsAndRetainsLabels() async throws {
        let input = try fixture("mask-rotations")
        let result = try await DocumentStep(tool: .redact, text: "MASKME").run([input], in: folder(), progress: progress)
        let file = try XCTUnwrap(result.files.first)
        let written = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertEqual(written.pageCount, 4)
        XCTAssertTrue(written.findString("MASKME", withOptions: []).isEmpty)
        // Independent display-space probes from the synthetic fixture. Do
        // not use the production transform to predict where to sample.
        let targets = [CGPoint(x: 100, y: 133), CGPoint(x: 667, y: 100),
                       CGPoint(x: 500, y: 667), CGPoint(x: 133, y: 500)]
        let keep = [CGPoint(x: 365, y: 442), CGPoint(x: 358, y: 370),
                    CGPoint(x: 225, y: 358), CGPoint(x: 442, y: 225)]
        for index in targets.indices {
            let ref = try XCTUnwrap(written.page(at: index)?.pageRef)
            let image = try XCTUnwrap(PDFRaster.png.render(ref))
            for offset in [-29.0, 0.0, 29.0] {
                let target = CGPoint(x: targets[index].x + (index % 2 == 0 ? offset : 0),
                                     y: targets[index].y + (index % 2 != 0 ? offset : 0))
                let ink = try darkness(image, center: target, radius: 4)
                XCTAssertGreaterThan(ink, 0.98)
            }
            let retained = try darkness(image, center: keep[index], radius: 22)
            XCTAssertGreaterThan(retained, 0.02)
            XCTAssertLessThan(retained, 0.4)
        }
        let attachment = XCTAttachment(data: try Data(contentsOf: file), uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "proof--mask-rotations.pdf--"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testKeywordWorkflowChecksScanEvenWithNativeHeaderOnUnmarkedPage() async throws {
        let directory = try folder()
        let size = CGSize(width: 600, height: 780)
        let label = "CONFIDENTIAL"
        let style: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 42), .foregroundColor: UIColor.black
        ]
        func mixed(_ secondLabel: String, file: String) throws -> URL {
            let scan = Imaging.canvas(CGSize(width: 600, height: 540)) { _ in
                (secondLabel as NSString).draw(at: CGPoint(x: 72, y: 170), withAttributes: style)
            }
            let url = directory.appending(path: file)
            try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).writePDF(to: url) { context in
                context.beginPage()
                (label as NSString).draw(at: CGPoint(x: 72, y: 130), withAttributes: style)
                context.beginPage()
                ("HEADER" as NSString).draw(at: CGPoint(x: 72, y: 44), withAttributes: style)
                scan.draw(at: CGPoint(x: 0, y: 175))
            }
            return url
        }
        let input = try mixed(label, file: "blocked.pdf")
        let data = try Data(contentsOf: input)
        let doc = try XCTUnwrap(PDFDocument(data: data))
        let plan = try RedactionPlan(doc, text: label, progress: progress)
        XCTAssertTrue(plan.unsearchable.isEmpty)
        XCTAssertEqual(plan.hits.first?.count, 1)
        XCTAssertTrue(plan.marks[1].isEmpty)
        let step = DocumentStep(tool: .redact, text: label)
        let workflow = Recipe(name: "Scan check", steps: [step, .init(tool: .extractText)])
        let outputs = try folder()
        do {
            _ = try await workflow.run([input], folder: outputs, progress: progress)
            XCTFail("A keyword inside a retained page image escaped verification")
        } catch let interruption as Recipe.Interruption {
            XCTAssertEqual(interruption.index, 0)
            XCTAssertTrue(interruption.reason.contains("2"))
            XCTAssertFalse(interruption.reason.contains(label))
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outputs.path).isEmpty)
        XCTAssertEqual(try Data(contentsOf: input), data)

        // A different scan on the unmarked page remains legible and keeps its
        // existing text. Verification must not reject every mixed document.
        let good = try mixed("APPROVED", file: "allowed.pdf")
        let result = try await step.run([good], in: outputs, progress: progress)
        let published = try XCTUnwrap(PDFDocument(url: XCTUnwrap(result.files.first)))
        XCTAssertEqual(published.pageCount, 2)
        XCTAssertTrue(published.page(at: 1)?.string?.contains("HEADER") == true)
        XCTAssertTrue(published.findString(label, withOptions: []).isEmpty)
        let partial = try folder()
        do {
            _ = try await step.run([good, input], in: partial, progress: progress)
            XCTFail("Incomplete batch published")
        } catch is DocumentIssue {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: partial.path).isEmpty)

        // Only the header is visible on page two. A plain copied page would
        // bring the original scan back when a reader removes its CropBox.
        let page = try XCTUnwrap(doc.page(at: 1))
        let visible = CGRect(x: 0, y: 600, width: 600, height: 180)
        page.setBounds(visible, for: .cropBox)
        let cropped = directory.appending(path: "cropped.pdf")
        XCTAssertTrue(doc.write(to: cropped))
        let source = try XCTUnwrap(PDFDocument(url: cropped)?.page(at: 1))
        XCTAssertEqual(source.bounds(for: .cropBox), visible)
        XCTAssertEqual(source.bounds(for: .mediaBox).height, 780)
        let clean = try await step.run([cropped], in: folder(), progress: progress)
        let export = try XCTUnwrap(clean.files.first)
        let copy = try XCTUnwrap(PDFDocument(url: export))
        let second = try XCTUnwrap(copy.page(at: 1))
        XCTAssertEqual(second.bounds(for: .mediaBox).size, visible.size)
        XCTAssertEqual(second.bounds(for: .cropBox), second.bounds(for: .mediaBox))
        XCTAssertTrue(second.string?.uppercased().contains("HEADER") == true)
        XCTAssertTrue(copy.findString(label, withOptions: [.caseInsensitive]).isEmpty)
        for (name, path) in [("mask-input", cropped), ("mask-cropped", export)] {
            let file = XCTAttachment(data: try Data(contentsOf: path), uniformTypeIdentifier: "com.adobe.pdf")
            file.name = "proof--\(name).pdf--"
            file.lifetime = .keepAlways
            add(file)
        }
    }

    private func darkness(_ image: CGImage, center: CGPoint, radius: CGFloat) throws -> Double {
        // The fixture is 600 × 800 points rendered at 3 pixels per point.
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let crop = try XCTUnwrap(image.cropping(to: rect.applying(CGAffineTransform(scaleX: 3, y: 3))))
        let buffer = try XCTUnwrap(CGContext(data: nil, width: crop.width, height: crop.height,
                                             bitsPerComponent: 8, bytesPerRow: crop.width,
                                             space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue))
        buffer.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        let pixels = UnsafeRawBufferPointer(start: try XCTUnwrap(buffer.data), count: crop.width * crop.height)
        return Double(pixels.filter { $0 < 32 }.count) / Double(pixels.count)
    }

    func testScanRequiresManualModeAndUntouchedPageRemainsSearchable() throws {
        let source = try XCTUnwrap(PDFDocument(url: fixture("mask-limit")))
        let scan = Imaging.canvas(CGSize(width: 240, height: 300)) { context in
            context.setFillColor(UIColor.red.cgColor)
            context.fill(CGRect(x: 40, y: 40, width: 60, height: 50))
        }
        source.insert(try XCTUnwrap(PDFPage(image: scan)), at: 0)
        let doc = try XCTUnwrap(PDFDocument(data: XCTUnwrap(source.dataRepresentation())))
        let stage = try folder()
        let file = stage.appending(path: "manual.pdf")
        XCTAssertThrowsError(try PageEngine.redact(doc, step: .init(tool: .redact, text: "KEY-01"),
                                                  to: file, progress: progress))
        let step = DocumentStep(tool: .redact, redactManual: true, redactX: 0.1, redactY: 0.1,
                                redactW: 0.4, redactH: 0.3)
        try PageEngine.redact(doc, step: step, to: file, progress: progress)
        let output = try XCTUnwrap(PDFDocument(url: file))
        XCTAssertEqual(output.pageCount, 2)
        XCTAssertTrue(output.page(at: 1)?.string?.contains("KEY-01") == true)
        let plan = try RedactionPlan(doc, text: "", progress: progress)
        let marks = try plan.validatedMarks(step)
        let broken = stage.appending(path: "broken.pdf")
        try Data("invalid PDF".utf8).write(to: broken)
        for invalid in [broken, try fixture("mask-limit")] {
            XCTAssertThrowsError(try RedactionOutput.verify(invalid, source: doc, plan: plan, marks: marks, progress: progress))
        }
    }
}
#endif
