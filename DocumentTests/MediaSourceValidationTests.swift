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
        session.importSources(job, count: items.count, labels: items.map { $0.name }) { folder, item in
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
    func testRenameNeverSilentlyUsesPreviousBytesAfterFailedOrCancelledSelection() async throws {
        let original = try XCTUnwrap(Imaging.canvas(CGSize(width: 50, height: 80)) { _ in }.pngData())
        let replacement = try XCTUnwrap(Imaging.canvas(CGSize(width: 80, height: 50)) { _ in }.pngData())
        XCTAssertNotEqual(original, replacement)
        let first = try fixture("旧图.png", original)
        let second = try fixture("新图.png", replacement)
        let broken = try fixture("新图.png", Data([0, 1]))
        let session = MediaSession()
        try await select([first], for: .rename, in: session)
        let initial = try XCTUnwrap(session.inputs.first)
        XCTAssertEqual(initial.sourceName, "旧图.png")
        func rename(_ prefix: String) async throws -> URL {
            let active = session.inputs
            session.perform(importing: false) { folder, _ in
                try await MediaProcessor.run(.rename, active, nil, prefix, folder)
            }
            await session.work?.value
            return try XCTUnwrap(session.results.first?.files.first?.url)
        }
        let saved = try await rename("原")
        XCTAssertEqual(try Data(contentsOf: saved), original)
        for cancel in [false, true] {
            try await select([cancel ? second : broken], for: .rename, in: session, cancelAfterCopy: cancel)
            let message = try XCTUnwrap(session.sourceIssue)
            session.settingsChanged()
            XCTAssertTrue(session.needsSourceConfirmation)
            XCTAssertEqual(session.sourceIssue, message)
            XCTAssertEqual(session.inputs.map(\.url), [initial.url])
            XCTAssertEqual(session.inputs.first?.sourceName, initial.sourceName)
            session.perform(importing: false) { _, _ in
                XCTFail("A changed prefix must not rename retained media without confirmation")
                return []
            }
            XCTAssertNil(session.work)
            await session.work?.value
            XCTAssertEqual(session.results.first?.files.first?.url, saved)
            XCTAssertEqual(try Data(contentsOf: saved), original)
            XCTAssertEqual(session.sourceIssue, message)
        }
        session.confirmOriginals()
        XCTAssertFalse(session.needsSourceConfirmation)
        let explicitlyKept = try await rename("确认")
        XCTAssertEqual(try Data(contentsOf: explicitlyKept), original)
        XCTAssertNotNil(session.sourceIssue)
        try await select([second], for: .rename, in: session)
        XCTAssertNil(session.sourceIssue)
        XCTAssertFalse(session.needsSourceConfirmation)
        XCTAssertEqual(session.inputs.first?.sourceName, "新图.png")
        let latest = try await rename("换入")
        XCTAssertEqual(latest.deletingPathExtension().lastPathComponent, "换入_001")
        XCTAssertEqual(try Data(contentsOf: latest), replacement)
        XCTAssertEqual(try Data(contentsOf: first), original)
        XCTAssertEqual(try Data(contentsOf: second), replacement)
    }

    @MainActor
    func testSizeEditAndInvalidPickerResponseKeepTheRetainedSourceWarning() async throws {
        let picture = try XCTUnwrap(Imaging.canvas(CGSize(width: 80, height: 60)) { _ in }.pngData())
        let good = try fixture("可用.png", picture)
        let session = MediaSession()
        session.importSources(.imageSize, count: 0) { _, _ in XCTFail("Empty selection"); return [] }
        XCTAssertNotNil(session.failure)
        XCTAssertFalse(session.needsSourceConfirmation)
        try await select([good], for: .imageSize, in: session)
        XCTAssertNil(session.failure)
        session.importSources(.imageSize, count: 2) { _, _ in XCTFail("Single selection only"); return [] }
        let issue = try XCTUnwrap(session.sourceIssue)
        session.size = "100"
        session.multiplier = 1_000
        session.settingsChanged()
        XCTAssertEqual(session.failure, issue)
        XCTAssertTrue(session.needsSourceConfirmation)
        session.resetResults()
        XCTAssertEqual(session.failure, issue)
        XCTAssertTrue(session.needsSourceConfirmation)
        try await select([good], for: .imageSize, in: session)
        XCTAssertNil(session.failure)
        XCTAssertFalse(session.needsSourceConfirmation)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(session.inputs.first?.url)), picture)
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
