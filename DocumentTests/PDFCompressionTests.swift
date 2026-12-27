#if os(iOS) && canImport(iToolbox)
import PDFKit
import UIKit
import XCTest
@testable import iToolbox

final class PDFCompressionTests: XCTestCase {
    private var progress: Progress { Progress(totalUnitCount: 1) }

    private func folder() throws -> URL {
        let url = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(url) }
        return url
    }

    // Keep clip operators, Form matrices and native pixel counts independent
    // of any optimizations made by the system's PDF writer.
    private func pdf(_ content: String, form: Bool = false, large: Bool = false) -> Data {
        func stream(_ body: String, _ keys: String = "") -> String {
            "<< \(keys) /Length \(body.utf8.count) >>\nstream\n\(body)\nendstream"
        }
        let fields = form ? "/AcroForm << /Fields [] >>" : ""
        let (width, height) = large ? (1200, 1600) : (360, 480)
        let image = String(repeating: "BBzz", count: width * height / 4)
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R \(fields) >>",
            "<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Contents 4 0 R "
                + "/Resources << /XObject << /Im 5 0 R /Fm 6 0 R >> >> >>",
            stream(content),
            stream(image, "/Type /XObject /Subtype /Image /Width \(width) /Height \(height) "
                + "/ColorSpace /DeviceGray /BitsPerComponent 8"),
            stream("2 0 0 2 0 0 cm /Im Do", "/Type /XObject /Subtype /Form /BBox [0 0 2 2] "
                + "/Matrix [0.5 0 0 0.5 0 0] /Resources << /XObject << /Im 5 0 R >> >>"),
        ]
        var data = "%PDF-1.7\n"
        var xref = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (index, object) in objects.enumerated() {
            xref += String(format: "%010d 00000 n \n", data.utf8.count)
            data += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let offset = data.utf8.count
        data += xref + "trailer\n<< /Root 1 0 R /Size \(objects.count + 1) >>\nstartxref\n\(offset)\n%%EOF\n"
        return Data(data.utf8)
    }

    func testOnlyFullPageScansAllowResampling() throws {
        let scan = "600 0 0 800 0 0 cm /Im Do"
        let stripes = (0..<128).map { "\($0 * 4) 0 1 800 re" }.joined(separator: " ")
        let accepted = [scan, "q 0 0 600 800 re W n \(scan) Q", "600 0 0 800 0 0 cm /Fm Do",
                        "q 0 0 20 20 re W n Q \(scan)", "1 0 0 1 30 40 cm 540 0 0 720 0 0 cm /Im Do"]
        let rejected = ["72 0 0 36 180 140 cm /Im Do", "72 0 0 36 180 140 cm /Fm Do",
                        "0 0 50 800 re W n \(scan)", "\(stripes) W n \(scan)", "\(stripes) W* n \(scan)",
                        "q \(scan) Q 20 0 0 20 10 10 cm /Im Do", "600 0 0 800 -300 0 cm /Im Do",
                        "q \(scan) Q 20 30 1 300 re f"]
        for content in accepted + rejected {
            let document = try XCTUnwrap(PDFDocument(data: pdf(content)))
            let page = try XCTUnwrap(document.page(at: 0))
            var edges = [Int]()
            let eligible = try PDFTextVisibility.permitsRasterCompression(page) { edges.append($0) }
            XCTAssertEqual(eligible, accepted.contains(content), content)
            XCTAssertEqual(edges, eligible ? [480] : [])
        }
    }

    func testUnattainableScanTargetKeepsFineStripesInsteadOfLastJPEG() throws {
        let source = try folder().appending(path: "scan.pdf")
        let original = pdf("600 0 0 800 0 0 cm /Im Do", large: true)
        try original.write(to: source)
        // A 960 px resample cannot preserve alternating two-pixel bars
        // across this 1200 x 1600 scan. Read the rendered result at 1:1.
        func contrast(_ file: URL) throws -> Double {
            let document = try XCTUnwrap(CGPDFDocument(file as CFURL))
            let page = try XCTUnwrap(document.page(at: 1))
            let raster = try XCTUnwrap(PDFRaster.compression.render(page, maximumEdge: 1600))
            let buffer = try XCTUnwrap(raster.dataProvider?.data)
            let data = buffer as Data
            let row = 800 * raster.bytesPerRow
            guard raster.width == 1200, raster.height == 1600, raster.bitsPerPixel == 32,
                  data.count >= row + 4800 else { throw DocumentIssue.write }
            var sum = 0
            for x in stride(from: 100, to: 1100, by: 4) {
                sum += abs(Int(data[row + 4 * x]) - Int(data[row + 4 * (x + 2)]))
            }
            return Double(sum) / 250
        }
        let before = try contrast(source)
        XCTAssertGreaterThan(before, 20)
        let job = try folder()
        let result = try PageEngine.compress([source], target: 1, in: job, progress: progress)
        XCTAssertEqual(result.misses, 1)
        let file = try XCTUnwrap(result.files.first)
        XCTAssertGreaterThanOrEqual(try contrast(file), 0.95 * before)
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: job.path), [source.lastPathComponent])
    }

    @MainActor
    func testBatchKeepsEachNameAndMeasuredStatusThroughPublishAndReopen() async throws {
        let name = "票据.Q1.pdf"
        let inputs = try [folder().appending(path: name), folder().appending(path: name)]
        let scan = "600 0 0 800 0 0 cm /Im Do"
        let originals = [pdf(scan), pdf(scan, form: true)]
        for (data, file) in zip(originals, inputs) { try data.write(to: file) }
        let step = DocumentStep(tool: .compress, target: originals[0].count)
        let output = try await Composer.convert(step, files: inputs, in: folder(), progress: progress)
        let names = [name, "票据.Q1 (2).pdf"]
        XCTAssertEqual(output.files.map(\.lastPathComponent), names)
        XCTAssertEqual(output.compressionFiles.map(\.sourceName), [name, name])
        XCTAssertEqual(output.compressionFiles.map(\.bytes), originals.map(\.count))
        XCTAssertEqual(output.compressionFiles.map { $0.exceeds(output.target) }, [false, true])
        XCTAssertEqual(output.misses, 1)
        XCTAssertFalse(output.earlierMiss)
        let composer = Composer(launch: DocumentLaunch(tool: .compress))
        let base = try DocumentOutputName.base(composer.defaultName, files: output.files)
        XCTAssertNil(base)
        let root = try folder()
        let store = Repository(root: root)
        let saved = try await store.publish(output.files, name: base, operation: "compress")
        XCTAssertEqual(saved.names, names)
        let renamed = try DocumentOutputName.base("资料.pdf", files: output.files, start: 9)
        let numbered = try await store.publish(output.files, name: renamed, operation: "compress", start: 9)
        XCTAssertEqual(numbered.names, ["资料-009.pdf", "资料-010.pdf"])
        let reloaded = try await Repository(root: root).records()
        XCTAssertEqual(reloaded.count, 2)
        for record in [saved, numbered] {
            let copy = try XCTUnwrap(reloaded.first { $0.id == record.id })
            XCTAssertEqual(copy.names, record.names)
            XCTAssertEqual(try copy.files.map { try Data(contentsOf: $0) }, originals)
        }
        XCTAssertEqual(try inputs.map { try Data(contentsOf: $0) }, originals)
    }

    @MainActor
    func testResumeKeepsEarlierMissSeparateFromCurrentBatchAndPageReview() async throws {
        let source = try folder().appending(path: "form.pdf")
        try pdf("600 0 0 800 0 0 cm /Im Do", form: true).write(to: source)
        let step = DocumentStep(tool: .compress, target: 1)
        let recipe = Recipe(name: "检查", steps: [.init(tool: .compress, target: 1), step])
        let checkpoint = Recipe.Interruption(recipe: recipe, index: 1, inputs: [source], earlierMiss: true,
                                             reason: "Interrupted")
        let result = try await checkpoint.resume(step, folder: folder(), progress: progress)
        XCTAssertEqual(result.misses, 1)
        XCTAssertTrue(result.earlierMiss)
        let session = DocumentSession()
        session.preview = result
        session.extracted(DocumentProduct(files: result.files), captures: [])
        XCTAssertEqual(session.preview?.misses, 0)
        XCTAssertEqual(session.preview?.earlierMiss, true)
    }

    func testMissKeepsHighQualityPhotoAndSubsequentTargetIsIndependent() async throws {
        let source = try folder().appending(path: "报名.png")
        let image = Imaging.canvas(CGSize(width: 820, height: 520)) { context in
            context.setFillColor(UIColor.black.cgColor)
            context.fill(CGRect(x: 50, y: 150, width: 480, height: 2))
        }
        let data = try XCTUnwrap(image.pngData())
        try data.write(to: source)
        let job = try folder()
        let compose = DocumentStep(tool: .compose, paper: .letter, horizontal: true)
        let tiny = DocumentStep(tool: .compress, target: 1)
        var recipe = Recipe(name: "照片", steps: [compose, tiny])
        let first = try await recipe.run([source], folder: job, progress: progress)
        let original = try XCTUnwrap(first.baseline)
        XCTAssertEqual(first.files, [original])
        XCTAssertEqual(first.before, first.after)
        XCTAssertEqual(first.misses, 1)
        XCTAssertFalse(first.earlierMiss)
        let kept = try FileManager.default.contentsOfDirectory(atPath: original.deletingLastPathComponent().path)
        XCTAssertEqual(kept, [original.lastPathComponent])
        recipe.steps += [.init(tool: .compress, target: 2_000_000), .init(tool: .rename, text: "报名表")]
        let result = try await recipe.run([source], folder: job, progress: progress)
        XCTAssertTrue(result.earlierMiss)
        XCTAssertEqual(result.misses, 0)
        XCTAssertEqual(result.target, 2_000_000)
        XCTAssertLessThanOrEqual(result.after, result.target)
        let repository = try Repository(root: folder())
        let record = try await repository.publish(result.files, name: recipe.steps.last?.text, operation: "workflow")
        XCTAssertEqual(record.names, ["报名表.pdf"])
        let saved = try XCTUnwrap(record.files.first)
        XCTAssertEqual(try saved.bytes(), result.after)
        let document = try XCTUnwrap(PDFDocument(url: saved))
        let page = try XCTUnwrap(document.page(at: 0))
        XCTAssertEqual(page.bounds(for: .mediaBox).size, CGSize(width: 792, height: 612))
        XCTAssertEqual(try Data(contentsOf: source), data)
    }
}
#endif
