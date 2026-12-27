#if canImport(iToolbox) && targetEnvironment(simulator)
import Foundation
import XCTest
#if canImport(UIKit)
import PDFKit
import UIKit
#endif
@testable import iToolbox

final class InboxTests: XCTestCase {
    // Two small, independent ZIPs, each containing a seven-byte text file.
    private let first = Data(base64Encoded: "UEsDBBQAAAAAALomm10/KyUgBwAAAAcAAAAHAAAAb25lLnR4dG9uZS50eHRQSwECFAMUAAAAAAC6JptdPyslIAcAAAAHAAAABwAAAAAAAAAAAAAAgAEAAAAAb25lLnR4dFBLBQYAAAAAAQABADUAAAAsAAAAAAA=")!
    private let second = Data(base64Encoded: "UEsDBBQAAAAAALomm135qJUrBwAAAAcAAAAHAAAAdHdvLnR4dHR3by50eHRQSwECFAMUAAAAAAC6Jptd+aiVKwcAAAAHAAAABwAAAAAAAAAAAAAAgAEAAAAAdHdvLnR4dFBLBQYAAAAAAQABADUAAAAsAAAAAAA=")!
    private let fm = FileManager.default

    private struct Fixture {
        let root: URL
        let group: URL
        var repository: Repository { Repository(root: root) }

        func batch(_ files: [Data], id: UUID = UUID()) throws -> URL {
            let folder = try DocumentDisk.directory(group.appending(path: "Inbox-" + id.uuidString))
            for (i, bytes) in files.enumerated() {
                try bytes.write(to: folder.appending(path: String(format: "Shared-%03d.zip", i + 1)))
            }
            return folder
        }
    }

    private func fixture() throws -> Fixture {
        let folder = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(folder) }
        return Fixture(root: folder.appending(path: "library"),
                       group: try DocumentDisk.directory(folder.appending(path: "group")))
    }

    private func interrupt(_ fixture: Fixture, at point: Repository.InboxCheckpoint) async throws {
        do {
            _ = try await fixture.repository.receive(in: fixture.group) { stage, _ in
                if stage == point { throw CancellationError() }
            }
            XCTFail("Did not reach the requested checkpoint")
        } catch is CancellationError {}
    }

    func testInvalidBatchBetweenTwoValidBatchesIsAtomicAndRetryable() async throws {
        let f = try fixture()
        let ids = (1...3).map { UUID(uuidString: "00000000-0000-0000-0000-00000000000\($0)")! }
        _ = try f.batch([first], id: ids[0])
        let bad = try f.batch([first, Data()], id: ids[1])
        _ = try f.batch([second, first], id: ids[2])
        let staged = try DocumentDisk.directory(f.group.appending(path: ".stage-" + UUID().uuidString))
        for _ in 0..<2 {
            let issues = try await f.repository.receive(in: f.group)
            XCTAssertEqual(issues.map(\.id), [ids[1]])
            XCTAssertTrue(issues.first?.canDiscard == true)
            let saved = try await f.repository.records()
            XCTAssertEqual(Set(saved.map(\.id)), [ids[0], ids[2]])
            let pair = try XCTUnwrap(saved.first { $0.id == ids[2] })
            XCTAssertEqual(try pair.files.map { try Data(contentsOf: $0) }, [second, first])
            XCTAssertEqual(try Data(contentsOf: bad.appending(path: "Shared-001.zip")), first)
        }
        try second.write(to: bad.appending(path: "Shared-002.zip"))
        let retry = try await f.repository.receive(in: f.group)
        XCTAssertTrue(retry.isEmpty)
        let saved = try await f.repository.records()
        XCTAssertEqual(Set(saved.map(\.id)), Set(ids))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: f.group.path), [staged.lastPathComponent])
    }

    func testCrashBeforeMoveRollsBackAndRechecksBothCopies() async throws {
        let f = try fixture()
        let inbox = try f.batch([first, second])
        try await interrupt(f, at: .prepared)
        let before = try await f.repository.records()
        XCTAssertTrue(before.isEmpty)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: inbox.path).count, 2)
        for _ in 0..<2 {
            let issues = try await f.repository.receive(in: f.group)
            XCTAssertTrue(issues.isEmpty)
            let saved = try await f.repository.records()
            XCTAssertEqual(saved.count, 1)
            XCTAssertEqual(try saved.flatMap(\.files).map { try Data(contentsOf: $0) }, [first, second])
        }
    }

    func testDestinationConflictNeverReplacesAnotherRecordOrLosesInbox() async throws {
        let f = try fixture()
        let original = f.group.appending(path: "outside.zip")
        try second.write(to: original)
        let other = try await f.repository.publish([original], name: "Other", operation: "store")
        let inbox = try f.batch([first], id: other.id)
        for _ in 0..<2 {
            let errors = try await f.repository.receive(in: f.group)
            XCTAssertEqual(errors.map(\.id), [other.id])
            XCTAssertEqual(try Data(contentsOf: other.files[0]), second)
            XCTAssertEqual(try Data(contentsOf: inbox.appending(path: "Shared-001.zip")), first)
        }
        try await f.repository.remove(other)
        let retry = try await f.repository.receive(in: f.group)
        XCTAssertTrue(retry.isEmpty)
        let records = try await f.repository.records()
        XCTAssertEqual(try records.flatMap(\.files).map { try Data(contentsOf: $0) }, [first])
        XCTAssertEqual(try Data(contentsOf: original), second)
    }

    func testPostCommitRestartPreservesLabelsRenamedCopyAndRemovedSibling() async throws {
        let f = try fixture()
        let inbox = try f.batch([first, second])
        try await interrupt(f, at: .published)
        let store = f.repository
        let initial = try await store.records()
        let batch = try XCTUnwrap(initial.first)
        let retained = try XCTUnwrap(batch.entries.last)
        try await store.update(retained.id, .tags(["A"]))
        try await store.update(retained.id, .toggleFavorite)
        let renamed = try await store.publish([retained.url], name: "Renamed", operation: "rename")
        try await store.remove(batch.entries[0].id)
        // Simulate a partial removal of the extension's directory.
        try fm.removeItem(at: inbox.appending(path: "Shared-001.zip"))
        for _ in 0..<2 {
            let issues = try await f.repository.receive(in: f.group)
            XCTAssertTrue(issues.isEmpty)
            let records = try await f.repository.records()
            XCTAssertEqual(Set(records.map(\.id)), [batch.id, renamed.id])
            let saved = try XCTUnwrap(records.first { $0.id == batch.id })
            XCTAssertEqual(saved.names, [retained.id.name])
            XCTAssertEqual(saved.entries.first?.labels.tags, ["A"])
            XCTAssertTrue(saved.entries.first?.labels.favorite == true)
            XCTAssertEqual(renamed.names, ["Renamed.zip"])
            XCTAssertEqual(try Data(contentsOf: renamed.files[0]), second)
            XCTAssertEqual(try Data(contentsOf: retained.url), second)
            XCTAssertFalse(fm.fileExists(atPath: inbox.path))
        }
    }

    func testCleanupFailureDoesNotResurrectRemovedOrClearedBatches() async throws {
        for clear in [false, true] {
            let f = try fixture()
            let inbox = try f.batch([first])
            let errors = try await f.repository.receive(in: f.group) { stage, _ in
                if stage == .published { throw CocoaError(.fileWriteNoPermission) }
            }
            XCTAssertEqual(errors.count, 1)
            XCTAssertFalse(try XCTUnwrap(errors.first).canDiscard)
            let records = try await f.repository.records()
            XCTAssertEqual(records.count, 1)
            if clear { try await f.repository.clear() }
            else { try await f.repository.remove(records[0]) }
            let issues = try await f.repository.receive(in: f.group)
            XCTAssertTrue(issues.isEmpty)
            let after = try await f.repository.records()
            XCTAssertTrue(after.isEmpty)
            XCTAssertFalse(fm.fileExists(atPath: inbox.path))
        }
    }

    func testDiscardRequiresTheConfirmedSnapshotAndNeverTouchesAnotherBatch() async throws {
        let f = try fixture()
        let id = UUID()
        let bad = try f.batch([first, Data("damaged".utf8)], id: id)
        let other = try f.batch([Data()])
        let issues = try await f.repository.receive(in: f.group)
        let stale = try XCTUnwrap(issues.first { $0.id == id })
        let replacement = bad.appending(path: "Shared-001.zip")
        try second.write(to: replacement, options: .atomic)
        let changed = try await f.repository.receive(in: f.group, discarding: stale)
        XCTAssertFalse(try XCTUnwrap(changed.first).canDiscard)
        XCTAssertEqual(try Data(contentsOf: replacement), second)
        let retried = try await f.repository.receive(in: f.group)
        let confirmed = try XCTUnwrap(retried.first { $0.id == id })
        let added = try f.batch([second])
        let result = try await f.repository.receive(in: f.group, discarding: confirmed)
        XCTAssertTrue(result.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: bad.path))
        XCTAssertTrue(fm.fileExists(atPath: other.path))
        XCTAssertEqual(try Data(contentsOf: added.appending(path: "Shared-001.zip")), second)
        let records = try await f.repository.records()
        XCTAssertTrue(records.isEmpty)
    }

    func testRestartAfterCleanupRetiresReceiptAndIgnoresUnrelatedFiles() async throws {
        let f = try fixture()
        let inbox = try f.batch([first])
        try await interrupt(f, at: .cleaned)
        XCTAssertFalse(fm.fileExists(atPath: inbox.path))
        let receipts = f.root.deletingLastPathComponent().appending(path: ".library-inbox")
        let other = receipts.appending(path: "unrelated")
        try second.write(to: other)
        let issues = try await f.repository.receive(in: f.group)
        XCTAssertTrue(issues.isEmpty)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: receipts.path), ["unrelated"])
        XCTAssertEqual(try Data(contentsOf: other), second)
        let records = try await f.repository.records()
        XCTAssertEqual(try records.flatMap(\.files).map { try Data(contentsOf: $0) }, [first])
    }

    func testReplacedSourceAfterPublicationIsNotRemovedOrImportedAgain() async throws {
        let f = try fixture()
        let inbox = try f.batch([first])
        try await interrupt(f, at: .published)
        let replacement = inbox.appending(path: "Shared-001.zip")
        try second.write(to: replacement, options: .atomic)
        let good = try f.batch([second])
        let issues = try await f.repository.receive(in: f.group)
        XCTAssertEqual(issues.count, 1)
        XCTAssertFalse(try XCTUnwrap(issues.first).canDiscard)
        XCTAssertEqual(try Data(contentsOf: replacement), second)
        XCTAssertFalse(fm.fileExists(atPath: good.path))
        let records = try await f.repository.records()
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(try Set(records.flatMap(\.files).map { try Data(contentsOf: $0) }), [first, second])
    }

    func testFiftyFilesRemainOrderedAndOversizedBatchIsNeverTruncated() async throws {
        let f = try fixture()
        let inputs = (0..<50).map { $0.isMultiple(of: 2) ? first : second }
        let overLimit = try f.batch(inputs + [first])
        _ = try f.batch(inputs)
        let issues = try await f.repository.receive(in: f.group)
        XCTAssertEqual(issues.count, 1)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: overLimit.path).count, 51)
        let saved = try await f.repository.records()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(try saved.flatMap(\.files).map { try Data(contentsOf: $0) }, inputs)
    }

    func testDamagedReceiptCannotEraseCopiesOrBlockAnotherShareOfTheSameFile() async throws {
        let f = try fixture()
        let id = UUID()
        let original = try f.batch([first], id: id)
        try await interrupt(f, at: .published)
        let receipt = f.root.deletingLastPathComponent().appending(path: ".library-inbox")
            .appending(path: id.uuidString).appending(path: "receipt")
        let bytes = try Data(contentsOf: receipt)
        let corrupt = Data("damaged".utf8)
        try corrupt.write(to: receipt, options: .atomic)
        let repeated = try f.batch([first])
        let issues = try await f.repository.receive(in: f.group)
        XCTAssertEqual(issues.map(\.id), [id])
        XCTAssertFalse(try XCTUnwrap(issues.first).canDiscard)
        XCTAssertEqual(try Data(contentsOf: receipt), corrupt)
        XCTAssertEqual(try Data(contentsOf: original.appending(path: "Shared-001.zip")), first)
        XCTAssertFalse(fm.fileExists(atPath: repeated.path))
        try bytes.write(to: receipt, options: .atomic)
        let retry = try await f.repository.receive(in: f.group)
        XCTAssertTrue(retry.isEmpty)
        let saved = try await f.repository.records()
        XCTAssertEqual(Set(saved.map(\.id)).count, 2)
        XCTAssertEqual(try saved.flatMap(\.files).map { try Data(contentsOf: $0) }, [first, first])
    }

    func testInterruptedDiscardNeverPublishesTheRemainingValidSubset() async throws {
        let f = try fixture()
        let bad = try f.batch([first, Data()])
        let issues = try await f.repository.receive(in: f.group)
        let issue = try XCTUnwrap(issues.first)
        do {
            _ = try await f.repository.receive(in: f.group, discarding: issue) { stage, _ in
                if stage == .discarded { throw CancellationError() }
            }
            XCTFail("Missing discard checkpoint")
        } catch is CancellationError {}
        try fm.removeItem(at: bad.appending(path: "Shared-002.zip"))
        let retry = try await f.repository.receive(in: f.group)
        XCTAssertTrue(retry.isEmpty)
        let saved = try await f.repository.records()
        XCTAssertTrue(saved.isEmpty)
        XCTAssertFalse(fm.fileExists(atPath: bad.path))
    }

    func testLinksAndUnrelatedPathsAreNeverFollowed() async throws {
        let f = try fixture()
        let original = f.group.appending(path: "original.zip")
        try first.write(to: original)
        let other = try DocumentDisk.directory(f.group.appending(path: "Inbox-unrelated"))
        let link = f.group.appending(path: "Inbox-" + UUID().uuidString)
        try fm.createSymbolicLink(at: link, withDestinationURL: other)
        let id = UUID()
        let bad = try f.batch([], id: id)
        try fm.createSymbolicLink(at: bad.appending(path: "Shared-001.zip"), withDestinationURL: original)
        let errors = try await f.repository.receive(in: f.group)
        XCTAssertEqual(errors.count, 2)
        let issue = try XCTUnwrap(errors.first { $0.id == id })
        XCTAssertTrue(issue.canDiscard)
        _ = try await f.repository.receive(in: f.group, discarding: issue)
        XCTAssertEqual(try Data(contentsOf: original), first)
        XCTAssertTrue(fm.fileExists(atPath: link.path))
        XCTAssertTrue(fm.fileExists(atPath: other.path))
        XCTAssertFalse(fm.fileExists(atPath: bad.path))
    }

    #if canImport(UIKit)
    func testMixedPDFImageAndZIPArePreservedBesideBrokenAndLockedPDFs() async throws {
        let f = try fixture()
        let valid = try f.batch([first])
        let invalid = try f.batch([second])
        let locked = try f.batch([second])
        let bounds = CGRect(x: 0, y: 0, width: 80, height: 80)
        let pdf = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            context.beginPage()
            context.cgContext.fill(bounds)
            context.beginPage()
            context.cgContext.fill(bounds)
        }
        let image = UIGraphicsImageRenderer(bounds: bounds).pngData { $0.cgContext.fill(bounds) }
        try pdf.write(to: valid.appending(path: "Shared-002.pdf"))
        try image.write(to: valid.appending(path: "Shared-003.png"))
        try Data("broken".utf8).write(to: invalid.appending(path: "Shared-002.pdf"))
        let document = try XCTUnwrap(PDFDocument(data: pdf))
        let protected = locked.appending(path: "Shared-002.pdf")
        XCTAssertTrue(document.write(to: protected, withOptions: [.ownerPasswordOption: "owner", .userPasswordOption: "user"]))
        XCTAssertEqual(PDFDocument(url: protected)?.isLocked, true)
        let encrypted = try Data(contentsOf: protected)
        let issues = try await f.repository.receive(in: f.group)
        XCTAssertEqual(issues.count, 2)
        XCTAssertTrue(issues.allSatisfy(\.canDiscard))
        XCTAssertTrue(fm.fileExists(atPath: invalid.path))
        XCTAssertEqual(try Data(contentsOf: protected), encrypted)
        XCTAssertEqual(try Data(contentsOf: locked.appending(path: "Shared-001.zip")), second)
        let records = try await f.repository.records()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(try records.flatMap(\.files).map { try Data(contentsOf: $0) }, [first, pdf, image])
    }
    #endif
}
#endif
