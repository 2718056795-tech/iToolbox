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
