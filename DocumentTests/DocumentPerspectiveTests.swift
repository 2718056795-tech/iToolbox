#if targetEnvironment(simulator)
import PDFKit
import UIKit
import XCTest

@testable import iToolbox

final class DocumentPerspectiveTests: XCTestCase {
    private func fixture(in folder: URL) throws -> URL {
        let image = Imaging.canvas(CGSize(width: 1024, height: 1400)) { context in
            context.setFillColor(UIColor(white: 0.12, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1400))
            func quadrilateral(_ points: [CGPoint], color: UIColor) {
                context.beginPath()
                context.addLines(between: points)
                context.closePath()
                context.setFillColor(color.cgColor)
                context.fillPath()
            }
            quadrilateral([CGPoint(x: 170, y: 120), CGPoint(x: 866, y: 180),
                           CGPoint(x: 962, y: 1260), CGPoint(x: 65, y: 1186)], color: .white)
            quadrilateral([CGPoint(x: 215, y: 227), CGPoint(x: 819, y: 280),
                           CGPoint(x: 828, y: 378), CGPoint(x: 205, y: 321)], color: .red)
            quadrilateral([CGPoint(x: 157, y: 966), CGPoint(x: 868, y: 1027),
                           CGPoint(x: 878, y: 1136), CGPoint(x: 146, y: 1072)], color: .blue)
            context.saveGState()
            context.translateBy(x: 272, y: 596)
            context.rotate(by: 0.086)
            ("SCAN" as NSString).draw(at: .zero, withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: 140), .foregroundColor: UIColor.black
            ])
            context.restoreGState()
        }
        let url = folder.appending(path: "input.png")
        try XCTUnwrap(image.pngData()).write(to: url)
        return url
    }

    private func retain(_ url: URL, name: String) throws {
        let proof = XCTAttachment(data: try Data(contentsOf: url), uniformTypeIdentifier: "public.data")
        proof.name = "proof--" + name + "--"
        proof.lifetime = .keepAlways
        add(proof)
    }

    // A resized photograph alone would still have sloping bands and dark
    // margins. Check the rendered pixels in both export formats.
    private func assertRectified(_ image: CGImage) throws {
        let width = 200, height = 300
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: format))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let data = try XCTUnwrap(context.data)
        let pixels = withExtendedLifetime(context) {
            Array(UnsafeRawBufferPointer(start: data, count: width * height * 4))
        }
        func center(_ x: Int, channel: Int) throws -> Double {
            let rows = (0..<height).filter { y in
                let offset = (y * width + x) * 4
                return pixels[offset + channel] > 185 && pixels[offset + 2 - channel] < 95
            }
            XCTAssertGreaterThan(rows.count, 12)
            let first = try XCTUnwrap(rows.first)
            let last = try XCTUnwrap(rows.last)
            return Double(first + last) / (2 * Double(height))
        }
        for channel in [0, 2] {
            let left = try center(60, channel: channel)
            let right = try center(140, channel: channel)
            XCTAssertLessThan(abs(right - left), 0.012)
            if channel == 0 { XCTAssertLessThan(max(left, right), 0.27) }
            else { XCTAssertGreaterThan(min(left, right), 0.71) }
        }
        for x in [9, 190] {
            let margin = (15..<285).map { Int(pixels[($0 * width + x) * 4 + 1]) }
            XCTAssertGreaterThan(margin.reduce(0, +) / margin.count, 225)
        }
    }

    func testRealRectangleDetectionOnKeystoneImageAndWorkflowReload() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let input = try fixture(in: folder)
        let original = try Data(contentsOf: input)
        let step = DocumentStep(tool: .filter, correctPerspective: true)
        let settings = Recipe(name: "Perspective", steps: [step])
        let saved = try JSONEncoder().encode(settings)
        let reload = try JSONDecoder().decode(Recipe.self, from: saved)
        XCTAssertTrue(reload.steps.first?.correctPerspective == true)
        let product = try await reload.run([input], folder: folder, progress: Progress(totalUnitCount: 1))
        let url = try XCTUnwrap(product.files.first)
        let image = try XCTUnwrap(UIImage(contentsOfFile: url.path))
        XCTAssertLessThan(image.size.width, 1000)
        XCTAssertGreaterThan(image.size.width, 580)
        XCTAssertLessThan(image.size.height, 1300)
        XCTAssertGreaterThan(image.size.height, 840)
        // The fixture's opposite edge lengths average 799 and 1078 pixels.
        XCTAssertEqual(image.size.width, 799, accuracy: 24)
        XCTAssertEqual(image.size.height, 1078, accuracy: 24)
        try assertRectified(XCTUnwrap(image.cgImage))
        XCTAssertEqual(try Data(contentsOf: input), original)
        try retain(input, name: "perspective-source.png")
        try retain(url, name: "perspective-output.png")

        let pdf = try await DocumentStep(tool: .compose, paper: .fit, correctPerspective: true)
            .run([input], in: folder, progress: Progress(totalUnitCount: 1))
        let document = try XCTUnwrap(PDFDocument(url: XCTUnwrap(pdf.files.first)))
        let page = try XCTUnwrap(document.page(at: 0))
        let box = page.bounds(for: .mediaBox)
        XCTAssertEqual(box.width / box.height, image.size.width / image.size.height, accuracy: 0.02)
        let ref = try XCTUnwrap(page.pageRef)
        try assertRectified(XCTUnwrap(PDFRaster.recognition.render(ref)))
        try retain(try XCTUnwrap(pdf.files.first), name: "perspective.pdf")
    }

    func testBlankImageDoesNotSilentlyExportOrOverwriteAnotherFile() throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let input = try fixture(in: folder)
        let blank = folder.appending(path: "blank.png")
        let plain = Imaging.canvas(CGSize(width: 900, height: 1200)) { _ in }
        try XCTUnwrap(plain.pngData()).write(to: blank)
        let outputs = try DocumentDisk.directory(folder.appending(path: "corrected"))
        let saved = outputs.appending(path: "Scan-1.png")
        try Data([1, 2, 3]).write(to: saved)
        let step = DocumentStep(tool: .filter, correctPerspective: true)
        XCTAssertThrowsError(try PhotoEngine.filtered([input, blank], step: step, folder: outputs,
                                                     progress: Progress(totalUnitCount: 2))) {
            XCTAssertTrue($0.localizedDescription.contains("2"))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outputs.path), ["Scan-1.png"])
        XCTAssertEqual(try Data(contentsOf: saved), Data([1, 2, 3]))
        let legacy = try JSONDecoder().decode(DocumentStep.self, from: Data(#"{"tool":"filter"}"#.utf8))
        XCTAssertFalse(legacy.correctPerspective)
        XCTAssertEqual(try PhotoEngine.filtered([blank], step: legacy, folder: outputs,
                                                progress: Progress(totalUnitCount: 1)).count, 1)
    }
}
#endif
