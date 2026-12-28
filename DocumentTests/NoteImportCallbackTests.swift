#if targetEnvironment(simulator)
import Combine
import Foundation
import UIKit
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
    func testFirstPDFCopySurvivesProviderRemovalAndSameNameReplacement() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            .appending(path: "Provider-Inbox")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let url = folder.appending(path: "Receipt.pdf")
        func receipt(_ number: String) -> Data {
            UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 450, height: 300)).pdfData { context in
                context.beginPage()
                ("Receipt \(number)" as NSString).draw(at: CGPoint(x: 36, y: 52), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 20), .foregroundColor: UIColor.black
                ])
            }
        }
        try receipt("31415").write(to: url)
        let session = NotesSession()
        var picker = PickerTransfer()
        session.picking = .files
        let request = session.importID
        XCTAssertTrue(picker.begin(.documents, folder: false))
        let selected = try XCTUnwrap(picker.capture([url], format: .documents).first)
        session.picking = nil
        // The provider is free to reclaim its temporary name when the delegate returns.
        try FileManager.default.removeItem(at: url)
        let later = receipt("92831")
        try later.write(to: url)
        let done = expectation(description: "The first selected PDF reached Notes")
        let observation = session.$status.dropFirst().filter { $0.isEmpty }.prefix(1).sink { _ in done.fulfill() }
        defer { observation.cancel() }
        session.importFile(selected, request: request, reference: nil, locale: .current)
        await fulfillment(of: [done], timeout: 15)
        XCTAssertNil(session.importIssue)
        XCTAssertFalse(session.busy)
        XCTAssertTrue(session.draft.contains("31415"))
        XCTAssertFalse(session.draft.contains("92831"))
        XCTAssertEqual(try Data(contentsOf: url), later)
        XCTAssertTrue(picker.begin(.documents, folder: false))
    }

    @MainActor
    func testLostNoteWaitsForReopenAndUsesOnlyTheNewSelection() async throws {
        // Keep the first path out of tmp/Inbox so failure happens in the
        // worker, after the delegate and Notes have both retired the route.
        let root = URL.cachesDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let session = NotesSession()
        let url = root.appendingPathComponent("Same.txt")
        try Data("old body".utf8).write(to: url)

        for reopening in [false, true] {
            XCTAssertEqual(session.retryNeedsOpen, reopening)
            session.picking = ImportRoute(isFolder: false, noteOpening: .tap)
            let request = session.importID
            let route = try XCTUnwrap(session.documentRoute)
            let history = try XCTUnwrap(route.history)
            XCTAssertIdentical(history, session.documentPicks)
            let copying = history.transfer.begin(.documents, folder: false)
            XCTAssertEqual(copying, !reopening)
            XCTAssertEqual(ImportFormat.documents.showsOpenButton(
                folder: false, multiple: false, singleTap: false, copying: copying,
                noteOpening: route.noteOpening), reopening)
            let selected = try XCTUnwrap(history.transfer.capture([url], format: .documents).first)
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
        XCTAssertFalse(session.retryNeedsOpen)
        XCTAssertTrue(session.documentPicks.transfer.begin(.documents, folder: false))
    }

    @MainActor
    func testConfirmedNotesKeepSelectionSeparateFromRetryAndRejection() async throws {
        let session = NotesSession()
        for retry in [false, true] {
            XCTAssertEqual(session.retryNeedsOpen, retry)
            session.picking = .files
            let route = try XCTUnwrap(session.documentRoute)
            let history = try XCTUnwrap(route.history)
            XCTAssertEqual(route.noteOpening, .confirm)
            XCTAssertFalse(route.singleTap)
            let copying = history.transfer.begin(.documents, folder: false)
            XCTAssertEqual(copying, !retry)
            XCTAssertTrue(ImportFormat.documents.showsOpenButton(
                folder: route.isFolder, multiple: false, singleTap: route.singleTap,
                copying: copying, noteOpening: route.noteOpening))
            session.picking = nil
            history.transfer.finish(receivedURL: false)
            session.pickerCancelled(route.id)
            XCTAssertFalse(session.acceptsImport(route.id))
            XCTAssertTrue(session.draft.isEmpty)
        }
        XCTAssertFalse(session.retryNeedsOpen)
    }

    @MainActor
    func testSourceChangeRetiresRequestButFullScreenPresentationDoesNot() async throws {
        let session = NotesSession()
        session.picking = .files
        let old = session.importID
        let oldHistory = try XCTUnwrap(session.documentRoute?.history)
        XCTAssertTrue(oldHistory.transfer.begin(.documents, folder: false))
        let delayed = try XCTUnwrap(oldHistory.transfer.finish(receivedURL: true))
        session.invalidateImport()
        delayed.markFailed()
        XCTAssertNotIdentical(oldHistory, session.documentPicks)
        XCTAssertFalse(session.retryNeedsOpen)
        XCTAssertFalse(session.acceptsImport(old))
        XCTAssertNil(session.picking)
        session.picking = .files
        let next = session.importID
        let history = try XCTUnwrap(session.documentRoute?.history)
        XCTAssertTrue(history.transfer.begin(.documents, folder: false))
        // onExitTool also runs when a full-screen picker covers the workspace.
        session.cancel()
        XCTAssertTrue(session.acceptsImport(next))
        XCTAssertEqual(session.picking?.id, next)
        session.pickerCancelled(old)
        XCTAssertFalse(session.retryNeedsOpen)
        XCTAssertEqual(session.picking?.id, next)
        // The modifier clears its route before calling the cancellation handler.
        history.transfer.finish(receivedURL: false)
        session.picking = nil
        session.pickerCancelled(next)
        XCTAssertFalse(session.acceptsImport(next))
        XCTAssertTrue(session.retryNeedsOpen)
        XCTAssertNil(session.importIssue)
        session.picking = .files
        XCTAssertFalse(session.retryNeedsOpen)
        let reopened = session.importID
        XCTAssertIdentical(session.documentRoute?.history, history)
        XCTAssertFalse(history.transfer.begin(.documents, folder: false))
        session.pickerCancelled(next)
        XCTAssertTrue(session.acceptsImport(reopened))
        XCTAssertFalse(session.retryNeedsOpen)
        history.transfer.finish(receivedURL: false)
        session.pickerCancelled(reopened)
        XCTAssertFalse(session.retryNeedsOpen)
        for createNote in [false, true] {
            session.picking = .files
            let active = try XCTUnwrap(session.documentRoute?.history)
            XCTAssertTrue(active.transfer.begin(.documents, folder: false))
            active.transfer.finish(receivedURL: false)
            session.pickerCancelled(session.importID)
            XCTAssertTrue(session.retryNeedsOpen)
            if createNote {
                session.startTextNote()
                XCTAssertFalse(session.retryNeedsOpen)
                session.clear()
            } else {
                session.invalidateImport()
            }
            XCTAssertNotIdentical(active, session.documentPicks)
            XCTAssertFalse(session.retryNeedsOpen)
        }
    }
}
#endif
