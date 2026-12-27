#if targetEnvironment(simulator)
import Combine
import Foundation
import XCTest
@testable import iToolbox

final class NoteImportCallbackTests: XCTestCase {
    private func document(_ name: String, in folder: URL) throws -> ImportItem {
        let file = folder.appendingPathComponent(name + ".txt")
        try Data("Body \(name)".utf8).write(to: file)
        return .document(file, format: .documents)
    }

    @MainActor
    func testDelayedFilesCallbackCannotReplaceTypedNoteOrReappearAfterClear() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let session = NotesSession()
        session.picking = .files
        let request = session.importID
        let item = try document("Old", in: folder)
        session.startTextNote()
        session.draft = "未保存的笔记"
        session.importFile(item, request: request, reference: nil, locale: .current)
        XCTAssertNil(session.picking)
        XCTAssertFalse(session.busy)
        XCTAssertEqual(session.title, "文字笔记")
        XCTAssertEqual(session.draft, "未保存的笔记")
        XCTAssertFalse(session.acceptsImport(session.importID))
        session.clear()
        session.importFile(item, request: request, reference: nil, locale: .current)
        XCTAssertFalse(session.busy)
        XCTAssertTrue(session.title.isEmpty)
        XCTAssertTrue(session.draft.isEmpty)
    }

    @MainActor
    func testReselectionAcceptsOnlyCurrentFolderDeliveryAfterPickerDismissal() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let session = NotesSession()
        session.picking = .files
        let old = session.importID
        let first = try document("First", in: folder)
        session.picking = .folder
        let current = session.importID
        let second = try document("Second", in: folder)
        session.importFile(first, request: old, reference: nil, locale: .current)
        XCTAssertFalse(session.busy)
        XCTAssertEqual(session.picking?.id, current)
        session.picking = nil  // DocumentImport clears its route before calling receive.
        XCTAssertTrue(session.acceptsImport(current))
        let finished = expectation(description: "Current document imported")
        let observation = session.$status.dropFirst().filter { $0.isEmpty }.prefix(1).sink { _ in
            finished.fulfill()
        }
        defer { observation.cancel() }
        session.importFile(second, request: current, reference: nil, locale: .current)
        XCTAssertTrue(session.busy)
        XCTAssertNotEqual(session.importID, current)
        await fulfillment(of: [finished], timeout: 5)
        XCTAssertNil(session.importIssue)
        XCTAssertEqual(session.title, "Second")
        XCTAssertEqual(session.draft, "# Second\n\nBody Second")
    }

    @MainActor
    func testLostScopedNoteWaitsForReopenAndUsesOnlyTheNewSelection() async throws {
        // Keep the first path out of tmp/Inbox so failure happens in the
        // worker, after the delegate and Notes have both retired the route.
        let root = URL.cachesDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = NotesSession()
        var picker = PickerTransfer()
        let url = root.appendingPathComponent("Same.txt")
        try Data("old body".utf8).write(to: url)

        for reopening in [false, true] {
            session.picking = .files
            let request = session.importID
            XCTAssertEqual(picker.begin(.documents, folder: false), reopening)
            let selected = try XCTUnwrap(picker.capture([url], format: .documents).first)
            session.picking = nil
            if !reopening { try FileManager.default.removeItem(at: url) }
            let finished = expectation(description: "Notes completed the selected request")
            let observation = session.$status.dropFirst().filter { $0.isEmpty }.prefix(1).sink { _ in
                finished.fulfill()
            }
            defer { observation.cancel() }
            session.importFile(selected, request: request, reference: nil, locale: .current)
            await fulfillment(of: [finished], timeout: 5)
            XCTAssertNil(session.picking)
            XCTAssertFalse(session.busy)
            if !reopening {
                XCTAssertNotNil(session.importIssue)
                XCTAssertTrue(session.title.isEmpty)
                XCTAssertTrue(session.draft.isEmpty)
                try Data("new body".utf8).write(to: url)
            }
        }
        XCTAssertNil(session.importIssue)
        XCTAssertEqual(session.title, "Same")
        XCTAssertEqual(session.draft, "# Same\n\nnew body")
        XCTAssertFalse(picker.begin(.documents, folder: false))
    }

    @MainActor
    func testSourceChangeRetiresRequestButFullScreenPresentationDoesNot() async {
        let session = NotesSession()
        session.picking = .files
        let old = session.importID
        session.invalidateImport()
        XCTAssertFalse(session.acceptsImport(old))
        XCTAssertNil(session.picking)
        session.picking = .files
        let next = session.importID
        // onExitTool also runs when a full-screen picker covers the workspace.
        session.cancel()
        XCTAssertTrue(session.acceptsImport(next))
        XCTAssertEqual(session.picking?.id, next)
    }
}
#endif
