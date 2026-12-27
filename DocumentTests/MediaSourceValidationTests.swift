#if os(iOS) && canImport(iToolbox)
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import iToolbox

final class MediaSourceValidationTests: XCTestCase {
    private func fixture(_ name: String, _ data: Data) throws -> URL {
        let folder = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(folder) }
        let url = folder.appending(path: name)
        try data.write(to: url)
        return url
    }

    @MainActor
    @discardableResult
    private func select(_ urls: [URL], for job: MediaJob, in session: MediaSession,
                        cancelAfterCopy: Bool = false) async throws -> URL {
        let items = ImportItem.documents(urls, format: job.fileFormat)
        var directory: URL?
        session.importSources(job, count: items.count) { folder, item in
            directory = folder
            let copies = try await MediaSources.documents(item.map { [items[$0.index]] } ?? items,
                                                          in: folder, forArrangement: job == .toPDF)
            if cancelAfterCopy { withUnsafeCurrentTask { $0?.cancel() } }
            return copies
        }
        await session.work?.value
        XCTAssertFalse(session.busy)
        return try XCTUnwrap(directory)
    }

    @MainActor
    func testSameNameCorruptPDFAndFailedBatchKeepOriginalAndGeneratedPages() async throws {
        let box = CGRect(x: 0, y: 0, width: 100, height: 140)
        let pdf = UIGraphicsPDFRenderer(bounds: box).pdfData { renderer in
            for offset in [10, 20] {
                renderer.beginPage()
                renderer.cgContext.fill(CGRect(x: offset, y: 20, width: 40, height: 40))
            }
        }
        let good = try fixture("Report.pdf", pdf)
        let garbage = Data("%PDF-1.7\nnot a document\n%%EOF".utf8)
        let bad = try fixture("Report.pdf", garbage)
        let session = MediaSession()
        let originalFolder = try await select([good], for: .fromPDF, in: session)
        XCTAssertNil(session.failure)
        let inputs = session.inputs
        let original = try XCTUnwrap(inputs.first?.url)
        session.perform(importing: false) { folder, _ in
            try await MediaProcessor.run(.fromPDF, inputs, nil, "", folder)
        }
        await session.work?.value
        // Retain only URLs and bytes. Holding MediaResult would mask premature folder cleanup.
        let id = try XCTUnwrap(session.latestResultID)
        let pages = try XCTUnwrap(session.results.first?.files.map(\.url))
        XCTAssertEqual(pages.count, 2)
        let contents = try pages.map { try Data(contentsOf: $0) }
        for selection in [[bad], [good, bad], [good]] {
            let cancelled = selection == [good]
            let rejected = try await select(selection, for: .fromPDF, in: session, cancelAfterCopy: cancelled)
            XCTAssertNotNil(session.failure)
            XCTAssertFalse(FileManager.default.fileExists(atPath: rejected.path))
            XCTAssertEqual(session.inputs.map(\.url), [original])
            XCTAssertEqual(session.latestResultID, id)
            XCTAssertEqual(session.results.first?.files.map(\.url), pages)
            XCTAssertEqual(try Data(contentsOf: original), pdf)
            XCTAssertEqual(try pages.map { try Data(contentsOf: $0) }, contents)
        }
        try await select([good], for: .fromPDF, in: session)
        XCTAssertNil(session.failure)
        XCTAssertTrue(session.results.isEmpty)
        XCTAssertNil(session.latestResultID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalFolder.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: id.path))
        XCTAssertEqual(try Data(contentsOf: good), pdf)
        XCTAssertEqual(try Data(contentsOf: bad), garbage)
    }

    @MainActor
    func testBadPhotoRejectsDocumentBatchButCutoutKeepsValidNumbersOnly() async throws {
        let picture = Imaging.canvas(CGSize(width: 80, height: 60)) { _ in }
        let good = try fixture("Photo.png", XCTUnwrap(picture.pngData()))
        let bad = try fixture("Photo.png", Data([137, 80, 78, 71, 13, 10, 26, 10]))
        let session = MediaSession()
        try await select([good], for: .toPDF, in: session)
        let first = try XCTUnwrap(session.inputs.first?.url)
        let rejected = try await select([good, bad], for: .toPDF, in: session)
        XCTAssertNotNil(session.failure)
        XCTAssertEqual(session.inputs.map(\.url), [first])
        XCTAssertFalse(FileManager.default.fileExists(atPath: rejected.path))
        let cutout = MediaSession()
        let folder = try await select([good, bad, good], for: .cutout, in: cutout)
        XCTAssertEqual(cutout.inputs.compactMap(\.selectionNumber), [1, 3])
        XCTAssertEqual(cutout.importIssues.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: bad.path))
        let cancelled = try await select([good, good], for: .cutout, in: cutout, cancelAfterCopy: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cancelled.path))
        XCTAssertEqual(cutout.inputs.compactMap(\.selectionNumber), [1, 3])
    }

    @MainActor
    func testDocumentBatchAcceptsMultipageTIFFAndRejectsAnimationWithoutReplacingIt() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        func pair(_ type: UTType, name: String) throws -> URL {
            let url = folder.appending(path: name)
            let writer = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 2, nil))
            let box = CGRect(x: 0, y: 0, width: 64, height: 64)
            for color in [UIColor.red, UIColor.blue] {
                let image = Imaging.canvas(box.size) { context in
                    context.setFillColor(color.cgColor)
                    context.fill(box)
                }
                CGImageDestinationAddImage(writer, try XCTUnwrap(image.cgImage), nil)
            }
            XCTAssertTrue(CGImageDestinationFinalize(writer))
            return url
        }
        let tiff = try pair(.tiff, name: "Pages.tiff")
        let gif = try pair(.gif, name: "Moving.gif")
        let session = MediaSession()
        try await select([tiff], for: .toPDF, in: session)
        XCTAssertNil(session.failure)
        let original = try XCTUnwrap(session.inputs.first?.url)
        try await select([gif], for: .toPDF, in: session)
        XCTAssertNotNil(session.failure)
        XCTAssertEqual(session.inputs.map(\.url), [original])
        XCTAssertEqual(try ImageFileSource.documentPages([original], limit: 2).count, 2)
        try await MediaInputValidation.check([gif], for: .png)
    }

    #if DEBUG && targetEnvironment(simulator)
    @MainActor
    func testLocalMovieRequiresADecodableFrameAndAudioWhenRequested() async throws {
        let movie = try fixture("Movie.mov", MediaOperationSample.sampleVideo())
        let broken = try fixture("Movie.mov", Data("broken movie".utf8))
        let session = MediaSession()
        try await select([movie], for: .audio, in: session)
        XCTAssertNil(session.failure)
        let saved = try XCTUnwrap(session.inputs.first?.url)
        let rejected = try await select([broken], for: .audio, in: session)
        XCTAssertNotNil(session.failure)
        XCTAssertEqual(session.inputs.map(\.url), [saved])
        XCTAssertFalse(FileManager.default.fileExists(atPath: rejected.path))
        XCTAssertEqual(try Data(contentsOf: saved), try Data(contentsOf: movie))
    }
    #endif
}
#endif
