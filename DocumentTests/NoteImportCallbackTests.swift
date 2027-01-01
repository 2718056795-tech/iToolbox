#if targetEnvironment(simulator)
import Combine
import Foundation
import SwiftUI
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
    func testLatePickerCannotTurnUnansweredCopyIntoSuccessfulReadBeforeHostUpdate() throws {
        let folder = try MediaFolder()
        defer { withExtendedLifetime(folder) {} }
        let file = folder.url.appendingPathComponent("Previous.txt")
        try Data("previous".utf8).write(to: file)
        let session = NotesSession()
        let host = ImportPicker.Host()
        defer { host.invalidate() }
        session.pickDocument(.tap)
        let first = try XCTUnwrap(session.documentRoute)
        let history = try XCTUnwrap(first.history)
        let old = session.documentImport(format: .documents) { _, _ in XCTFail("Late selection") }
        host.request(old.picker)
        XCTAssertEqual(first.noteOpening, .tap)
        XCTAssertTrue(history.transfer.begin(.documents, folder: false))

        // Files vanished without cancelling. The user reopened it, but
        // updateUIViewController has not yet installed the new delegate.
        session.pickDocument(.tap)
        let next = try XCTUnwrap(session.documentRoute)
        XCTAssertNotEqual(first.id, next.id)
        XCTAssertEqual(next.noteOpening, .confirm)
        XCTAssertNil(old.route)
        host.picked([file], for: first.id)
        XCTAssertTrue(history.transfer.needsAlternateRead(for: .documents))
        XCTAssertEqual(session.picking?.id, next.id)
        XCTAssertFalse(session.busy)
        XCTAssertNil(session.importIssue)

        let retry = session.documentImport(format: .documents) { _, _ in XCTFail("Unexpected selection") }
        host.request(retry.picker)
        XCTAssertFalse(history.transfer.begin(.documents, folder: false))
        host.cancel(first.id)
        host.picked([], for: first.id)
        XCTAssertEqual(session.picking?.id, next.id)
        host.cancel(next.id)
        XCTAssertFalse(session.acceptsImport(next.id))
        XCTAssertFalse(session.retryingDocument)
        XCTAssertTrue(session.retriedDocument)
        XCTAssertNil(session.importIssue)
        session.pickDocument(.tap)
        XCTAssertEqual(session.documentRoute?.noteOpening, .tap)
        XCTAssertFalse(session.retriedDocument)
    }

    @MainActor
    func testReplacedRequestBeforePresentationDoesNotAdvanceReadHistory() throws {
        for explicitCancel in [false,true] {
            let session = NotesSession()
            session.pickDocument(.tap)
            let old = session.importID
            session.pickDocument(.tap)
            XCTAssertFalse(session.acceptsImport(old))
            let current = try XCTUnwrap(session.documentRoute)
            let history = try XCTUnwrap(current.history)
            XCTAssertFalse(session.retryingDocument)
            XCTAssertEqual(current.noteOpening, .tap)
            XCTAssertTrue(history.transfer.begin(.documents, folder: false))
            history.onDocumentStart?()
            if explicitCancel {
                session.picking = nil
                history.transfer.finish(receivedURL: false)
                session.pickerCancelled(current.id)
            }
            XCTAssertTrue(session.retryingDocument)
            session.pickDocument(.tap)
            let next = try XCTUnwrap(session.documentRoute)
            XCTAssertEqual(next.noteOpening, .confirm)
            XCTAssertFalse(history.transfer.begin(.documents, folder: false))
            XCTAssertFalse(session.retryingDocument)
            session.pickDocument(.tap)
            XCTAssertEqual(session.documentRoute?.noteOpening, .tap)
        }
    }

    @MainActor
    func testSilentDismissalsKeepDelegateUntilExplicitReplacementAndConfirmOnlyOnce() {
        let session = NotesSession()
        for opening in [NoteDocumentOpening.tap, .confirm, .tap] {
            let previous = session.importID
            session.pickDocument(.tap)
            XCTAssertFalse(session.acceptsImport(previous))
            XCTAssertEqual(session.documentRoute?.noteOpening, opening)
            XCTAssertEqual(session.documentPicks.transfer.begin(.documents, folder: false), opening == .tap)
            session.cancel() // A full-screen transition is not a picker cancellation.
            XCTAssertTrue(session.acceptsImport(session.importID))
            XCTAssertEqual(session.retriedDocument, opening == .confirm)
        }
        session.invalidateImport()
        XCTAssertFalse(session.retryingDocument)
        XCTAssertFalse(session.retriedDocument)
    }

    @MainActor
    func testConfirmationRejectsMultipleFilesAndAnEmptyResponseAllowsExplicitRetry() throws {
        let session = NotesSession()
        let host = ImportPicker.Host()
        defer { host.invalidate() }
        let folder = try MediaFolder()
        defer { withExtendedLifetime(folder) {} }
        let item = try document("One", in: folder.url)
        let file = folder.url.appendingPathComponent("One.txt")
        for urls in [[file, file], []] {
            session.pickDocument(.confirm)
            let route = try XCTUnwrap(session.documentRoute)
            XCTAssertEqual(route.noteOpening, .confirm)
            let current = session.documentImport(format: .documents) { _, _ in XCTFail("Rejected pick delivered") }
            host.request(current.picker)
            XCTAssertTrue(session.documentPicks.transfer.begin(.documents, folder: false))
            host.picked(urls, for: route.id)
            XCTAssertFalse(session.acceptsImport(route.id))
            current.receive([item])
            host.picked([file], for: route.id)
            XCTAssertNil(session.picking)
            XCTAssertNotNil(session.importIssue)
            XCTAssertFalse(session.busy)
            XCTAssertTrue(session.draft.isEmpty)
            XCTAssertEqual(session.retryNeedsOpen, urls.isEmpty)
        }
        // A cached guest folder can bypass the system picker entirely.
        let previous = session.documentPicks
        session.picking = .folder
        let browser = session.documentImport(format: .documents) { _, _ in XCTFail("Obsolete folder delivered") }
        browser.route = nil
        XCTAssertNotIdentical(previous, session.documentPicks)
        XCTAssertFalse(session.retryNeedsOpen)
        let handoff = session.importID
        XCTAssertTrue(session.acceptsImport(handoff))
        browser.onCancel?()
        XCTAssertFalse(session.acceptsImport(handoff))
        browser.receive([item])
        session.pickDocument(.tap)
        browser.receive([item])
        browser.onCancel?()
        XCTAssertEqual(session.documentRoute?.noteOpening, .tap)
        XCTAssertNil(session.importIssue)
    }

    @MainActor
    func testCancelThenRepickSameTemporaryNamePinsOnlyNewSelectionAndDeliversOnce() async throws {
        let folder = try MediaFolder()
        defer { withExtendedLifetime(folder) {} }
        let file = folder.url.appendingPathComponent("Same.txt")
        let session = NotesSession()
        let host = ImportPicker.Host()
        defer { host.invalidate() }
        for cancel in [true, false] {
            let body = cancel ? "cancelled" : "chosen"
            try Data(body.utf8).write(to: file, options: .atomic)
            session.pickDocument(.tap)
            let request = session.importID
            var deliveries = 0
            let current = session.documentImport(format: .documents) { items, id in
                deliveries += 1
                XCTAssertEqual(id, request)
                XCTAssertNil(session.picking)
                XCTAssertEqual(items.count, 1)
                if let item = items.first {
                    session.importFile(item, request: id, reference: nil, locale: .current)
                }
            }
            let finished = expectation(description: "Selection settled")
            let observation = session.$status.dropFirst().filter { $0.isEmpty }.prefix(1).sink { _ in
                finished.fulfill()
            }
            defer { observation.cancel() }
            host.request(current.picker)
            XCTAssertTrue(session.documentPicks.transfer.begin(.documents, folder: false))
            host.picked([file], for: request)
            XCTAssertTrue(session.busy)
            // The provider reuses its path before the main actor yields.
            try Data("unselected replacement".utf8).write(to: file, options: .atomic)
            if cancel {
                session.cancel()
                session.cancel()
                XCTAssertTrue(session.isCancelling)
                XCTAssertTrue(session.progress?.isCancelled == true)
                session.pickDocument(.tap)
                XCTAssertNil(session.picking)
            }
            host.picked([file], for: request)
            host.cancel(request)
            await fulfillment(of: [finished], timeout: 5)
            current.receive([.document(file, format: .documents)])
            XCTAssertEqual(deliveries, 1)
            XCTAssertFalse(session.busy)
            XCTAssertFalse(session.isCancelling)
            XCTAssertNil(session.progress)
            XCTAssertNil(session.importIssue)
            XCTAssertNil(session.message)
            XCTAssertEqual(session.draft, cancel ? "" : "# Same\n\nchosen")
            XCTAssertEqual(try Data(contentsOf: file), Data("unselected replacement".utf8))
        }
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
