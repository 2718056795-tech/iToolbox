#if os(iOS) && canImport(iToolbox)
import UIKit
import XCTest
@testable import iToolbox

final class SignatureConsentAppTests: XCTestCase {
    private func stage() throws -> URL {
        let root = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(root) }
        return root
    }

    @MainActor
    func testRemovalKeepsSelectedInkAndSignaturesAddedBeforeAndDuringConfirmation() throws {
        let store = SignatureStore(folder: try stage())
        let ink = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 12)).pngData { context in
            context.cgContext.fill(CGRect(x: 2, y: 4, width: 28, height: 3))
        }
        try store.save(ink)
        let file = try XCTUnwrap(store.list().first)
        let step = DocumentStep(tool: .sign, ink: try store.read(file))
        try store.save(ink)
        let request = try store.prepareRemoval(file)
        XCTAssertEqual(try store.list().count, 2)
        try store.save(ink)
        let others = try store.list().filter { $0 != file }
        try store.confirmRemoval(request)
        XCTAssertEqual(step.ink, ink)
        XCTAssertThrowsError(try store.confirmRemoval(request))
        XCTAssertEqual(try store.list(), others)
        for other in others { XCTAssertEqual(try store.read(other), ink) }
        try store.remove(XCTUnwrap(others.first))
        XCTAssertEqual(try store.list().count, 1)
    }

    func testReplacementWithSameNameAndBytesAndInPlaceEditBlockRemoval() throws {
        let store = SignatureStore(folder: try stage())
        let file = store.folder.appending(path: "saved.png")
        let bytes = Data([1, 2])
        try bytes.write(to: file)
        let original = try store.prepareRemoval(file)
        try bytes.write(to: file, options: .atomic)
        XCTAssertThrowsError(try store.confirmRemoval(original))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let replacement = try store.prepareRemoval(file)
        try Data([3, 4, 5]).write(to: file)
        XCTAssertThrowsError(try store.confirmRemoval(replacement))
        XCTAssertEqual(try Data(contentsOf: file), Data([3, 4, 5]))
    }

    func testLinksAndDirectoriesCannotBeRemovedAsSignatures() throws {
        let root = try stage(), fm = FileManager.default
        let store = SignatureStore(folder: try DocumentDisk.directory(root.appending(path: "saved")))
        let outside = root.appending(path: "outside.png")
        let file = store.folder.appending(path: "saved.png")
        try Data([1]).write(to: outside)
        try Data([2]).write(to: file)
        XCTAssertThrowsError(try store.prepareRemoval(outside))
        let request = try store.prepareRemoval(file)
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: outside)
        XCTAssertThrowsError(try store.confirmRemoval(request))
        XCTAssertThrowsError(try store.prepareRemoval(file))
        XCTAssertThrowsError(try store.remove(file))
        XCTAssertEqual(try LibraryStorage.type(at: file), .typeSymbolicLink)
        try fm.removeItem(at: file)
        try fm.linkItem(at: outside, to: file)
        XCTAssertThrowsError(try store.prepareRemoval(file))
        XCTAssertThrowsError(try store.remove(file))
        try fm.removeItem(at: file)
        try fm.createDirectory(at: file, withIntermediateDirectories: false)
        let child = file.appending(path: "keep")
        try Data([3]).write(to: child)
        XCTAssertThrowsError(try store.remove(file))
        XCTAssertEqual(try Data(contentsOf: child), Data([3]))
        XCTAssertEqual(try Data(contentsOf: outside), Data([1]))
    }

    func testLinkedParentCannotReuseAnEarlierConfirmation() throws {
        let root = try stage(), fm = FileManager.default
        let folder = try DocumentDisk.directory(root.appending(path: "saved"))
        let store = SignatureStore(folder: folder)
        let file = folder.appending(path: "ink.png")
        try Data([1]).write(to: file)
        let request = try store.prepareRemoval(file)
        let moved = root.appending(path: "moved")
        try fm.moveItem(at: folder, to: moved)
        try fm.createSymbolicLink(at: folder, withDestinationURL: moved)
        XCTAssertThrowsError(try store.confirmRemoval(request))
        XCTAssertThrowsError(try store.prepareRemoval(file))
        XCTAssertEqual(try Data(contentsOf: moved.appending(path: "ink.png")), Data([1]))
    }

    @MainActor
    func testOnlyManualMultiFileSigningPromptsAndRechecksStagedVersions() throws {
        let root = try stage(), session = DocumentSession()
        defer { session.finish() }
        let launch = DocumentLaunch(tool: .sign)
        let step = DocumentStep(tool: .sign, page: 2, ink: Data([7]))
        // Metadata fixtures only. No PDF is opened or processed.
        let first = root.appending(path: "first.pdf"), second = root.appending(path: "second.pdf")
        try Data([1]).write(to: first)
        try Data([2]).write(to: second)
        session.files = [first]
        XCTAssertNil(SignatureConsent.Batch(session: session, launch: launch, step: step))
        session.files.append(second)
        let batch = try XCTUnwrap(SignatureConsent.Batch(session: session, launch: launch, step: step))
        XCTAssertNil(SignatureConsent.Batch(session: session, launch: launch, step: .init(tool: .sign)))
        XCTAssertNil(SignatureConsent.Batch(session: session, launch: launch, step: .init(tool: .ink, ink: step.ink)))
        let recipe = DocumentLaunch(tool: .sign, recipe: Recipe(name: "Legacy", steps: [step]))
        XCTAssertNil(SignatureConsent.Batch(session: session, launch: recipe, step: step))
        var consent = SignatureConsent()
        XCTAssertTrue(consent.request(batch, versions: batch.versions))
        let request = try XCTUnwrap(consent.pending)
        try Data([2]).write(to: second, options: .atomic)
        XCTAssertFalse(consent.confirm(request, current: batch, versions: batch.versions))
        session.saving = true
        XCTAssertNil(SignatureConsent.Batch(session: session, launch: launch, step: step))
        session.saving = false
        XCTAssertNil(session.work)
        XCTAssertNil(session.preview)
    }
}
#endif
