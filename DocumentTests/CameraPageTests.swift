#if targetEnvironment(simulator)
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import iToolbox

/// Test exactly the page handling used after VisionKit calls its delegate.
/// No camera or permission grant is simulated here.
final class CameraPageTests: XCTestCase {
    private func sample(_ index: Int) -> UIImage {
        Imaging.canvas(CGSize(width: 160 + index * 48, height: 210)) { context in
            context.setFillColor(index == 0 ? UIColor.red.cgColor : UIColor.blue.cgColor)
            context.fill(CGRect(x: 20, y: 20, width: 100, height: 140))
        }
    }

    func testPagesUseCaptureOrderAndPreserveNamesAcrossSelections() throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let old = folder.appending(path: "Scan 1.jpg")
        let original = try XCTUnwrap(sample(1).jpegData(compressionQuality: 0.8))
        try original.write(to: old)
        let other = try DocumentDisk.directory(folder.appending(path: "previous")).appending(path: "scan 2.JPG")
        try original.write(to: other)
        let progress = Progress(totalUnitCount: 1)
        var requested = [Int]()
        let files = try CameraPages.write(count: 2, in: folder, previous: [old, other],
                                          progress: progress) { index in
            requested.append(index)
            return self.sample(index)
        }
        XCTAssertEqual(requested, [0, 1])
        XCTAssertEqual(files.map(\.lastPathComponent), ["Scan 1 (2).jpg", "Scan 2 (2).jpg"])
        XCTAssertEqual(try files.map { try XCTUnwrap(UIImage(contentsOfFile: $0.path)?.cgImage?.width) }, [160, 208])
        XCTAssertEqual(try Data(contentsOf: old), original)
        XCTAssertEqual(try Data(contentsOf: other), original)
        XCTAssertEqual(progress.completedUnitCount, 2)
        XCTAssertEqual(progress.totalUnitCount, 2)
    }

    func testFailureCancellationAndLimitsLeaveNoPartialScan() throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        for count in [-1, 0, PDFBook.limit + 1, Int.max] {
            XCTAssertThrowsError(try CameraPages.write(count: count, in: folder, previous: [],
                                                        progress: Progress(totalUnitCount: 1)) { index in
                XCTFail("Read a page from an invalid scan")
                return self.sample(index)
            })
        }
        for cancel in [true, false] {
            let progress = Progress(totalUnitCount: 1)
            XCTAssertThrowsError(try CameraPages.write(count: 2, in: folder, previous: [], progress: progress) { index in
                if index == 1 {
                    if cancel { progress.cancel() } else { throw DocumentIssue.invalid }
                }
                return self.sample(index)
            }) { error in
                XCTAssertEqual(error is CancellationError, cancel)
            }
            XCTAssertEqual(progress.completedUnitCount, 1)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        }
    }

    func testCapacityExpandsTIFFAndPDFBeforeReadingAnyCapture() throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let file = folder.appending(path: "two.tiff")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            file as CFURL, UTType.tiff.identifier as CFString, 2, nil))
        for i in 0...1 { CGImageDestinationAddImage(destination, try XCTUnwrap(sample(i).cgImage), nil) }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let pdf = folder.appending(path: "two.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 220)).writePDF(to: pdf) { context in
            for i in 0...1 {
                context.beginPage()
                sample(i).draw(at: .zero)
            }
        }
        let p = Progress(totalUnitCount: 1)
        XCTAssertNoThrow(try CameraPages.validate(count: PDFBook.limit - 2, previous: [file], tool: .filter, progress: p))
        XCTAssertThrowsError(try CameraPages.write(count: PDFBook.limit - 1, in: folder, previous: [file],
                                                   progress: p) { index in
            XCTFail("Read a camera page despite the expanded page limit")
            throw DocumentIssue.invalid
        })
        XCTAssertThrowsError(try CameraPages.validate(count: 1, previous: [file], tool: .cards, progress: p))
        for (tool, limit) in [(DocumentTool.table, TableReader.limit), (.barcodes, BarcodeReport.maxSheets)] {
            XCTAssertNoThrow(try CameraPages.validate(count: limit - 4, previous: [file, pdf], tool: tool, progress: p))
            XCTAssertThrowsError(try CameraPages.validate(count: limit - 3, previous: [file, pdf], tool: tool, progress: p))
        }
        p.cancel()
        XCTAssertThrowsError(try CameraPages.validate(count: 1, previous: [file], tool: .filter, progress: p)) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), ["two.tiff", "two.pdf"])
    }

    @MainActor
    func testOnlyPublishedPreviewInputsStopRequiringConfirmation() async throws {
        let editor = DocumentSession()
        defer { editor.finish() }
        editor.addCaptures { folder, p in
            try CameraPages.write(count: 2, in: folder, previous: [], progress: p, image: self.sample)
        }
        await editor.work?.value
        XCTAssertEqual(editor.pendingCaptures.count, 2)
        let first = try XCTUnwrap(editor.files.first)
        let second = try XCTUnwrap(editor.files.last)
        editor.files.removeFirst()
        XCTAssertEqual(editor.pendingCaptures, [second])
        editor.process { folder, progress in
            try await DocumentStep(tool: .filter).run([second], in: folder, progress: progress)
        } ready: { _ in } interrupted: { _ in XCTFail("Unexpected interruption") }
        await editor.work?.value
        let snapshot = editor.previewCaptures
        XCTAssertEqual(snapshot, [second])
        XCTAssertEqual(editor.pendingCaptures, snapshot)
        editor.files.append(first)
        editor.addCaptures { folder, p in
            try CameraPages.write(count: 1, in: folder, previous: editor.files, progress: p, image: self.sample)
        }
        await editor.work?.value
        let third = try XCTUnwrap(editor.files.last)
        XCTAssertEqual(editor.pendingCaptures.count, 3)
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let repository = Repository(root: root)
        let output = try XCTUnwrap(editor.preview?.files)
        do {
            _ = try await editor.publish(output, captures: snapshot, name: "/", operation: "filter", repository: repository)
            XCTFail("Invalid name was published")
        } catch { XCTAssertTrue(error is DocumentIssue) }
        XCTAssertEqual(editor.pendingCaptures.count, 3)
        let saved = try await editor.publish(output, captures: snapshot, name: "Scan", operation: "filter", repository: repository)
        XCTAssertEqual(saved.files.count, 1)
        XCTAssertEqual(editor.pendingCaptures, [first, third])
        editor.files.removeAll { $0 != second }
        XCTAssertTrue(editor.pendingCaptures.isEmpty)
    }

    func testSelectedWorkflowPagesOnlyCoverTheCorrespondingCaptures() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let progress = Progress(totalUnitCount: 1)
        let inputs = try CameraPages.write(count: 2, in: folder, previous: [], progress: progress, image: sample)
        let recipe = Recipe(name: "Select", steps: [.init(tool: .compose), .init(tool: .pages)])
        let result = try await recipe.run(inputs, folder: folder, progress: progress)
        let book = try XCTUnwrap(result.book)
        let last = try XCTUnwrap(book.pages.last)
        let (product, saved) = try await Composer.extract([last], folder, Progress(totalUnitCount: 1),
                                                         from: book, inputs: inputs, captures: Set(inputs),
                                                         steps: recipe.steps.map(\.tool))
        XCTAssertEqual(saved, [try XCTUnwrap(inputs.last)])
        try DocumentDisk.verify(XCTUnwrap(product.files.first), pages: 1)
    }

    @MainActor
    func testSignatureReplacementBlocksProcessingAndNeverRestoresOldInk() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let file = folder.appending(path: "new.png")
        try XCTUnwrap(sample(1).pngData()).write(to: file)
        let editor = DocumentSession()
        defer { editor.finish() }
        let old = try XCTUnwrap(sample(0).pngData())
        var ink: Data? = old
        let binding = Binding<Data?>(get: { ink }, set: { ink = $0 })
        editor.importSignature(file, into: binding)
        XCTAssertTrue(editor.busy)
        XCTAssertNil(ink)
        editor.addInputs { _, _ in XCTFail("Accepted competing work"); return [] }
        editor.cancel()
        await editor.work?.value
        XCTAssertNil(ink)
        XCTAssertNil(editor.failure)

        ink = old
        editor.importSignature(folder.appending(path: "missing.png"), into: binding)
        await editor.work?.value
        XCTAssertNil(ink)
        XCTAssertNotNil(editor.failure)

        editor.importSignature(file, into: binding)
        ink = old
        await editor.work?.value
        XCTAssertEqual(ink, old)
        editor.importSignature(file, into: binding)
        await editor.work?.value
        XCTAssertFalse(editor.busy)
        XCTAssertNil(editor.failure)
        XCTAssertEqual(UIImage(data: try XCTUnwrap(ink))?.cgImage?.width, 208)

        editor.importSignature(file, into: binding)
        try FileManager.default.removeItem(at: file)
        // The same temporary path now refers to different image bytes.
        try old.write(to: file)
        await editor.work?.value
        XCTAssertNil(editor.failure)
        XCTAssertEqual(UIImage(data: try XCTUnwrap(ink))?.cgImage?.width, 208)
        let invalid = folder.appending(path: "wrong.png")
        try XCTUnwrap(sample(0).jpegData(compressionQuality: 0.8)).write(to: invalid)
        editor.importSignature(invalid, into: binding)
        await editor.work?.value
        XCTAssertNil(ink)
        XCTAssertNotNil(editor.failure)
    }
}
#endif
