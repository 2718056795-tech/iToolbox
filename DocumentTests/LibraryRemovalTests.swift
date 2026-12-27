#if canImport(iToolbox)
import Foundation
import XCTest
@testable import iToolbox

final class LibraryRemovalTests: XCTestCase {
    private enum Interruption: Error { case stopped }

    private func batch(single: Bool = false) async throws -> DocumentRecord {
        let root = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(root) }
        let sources = try (single ? ["一.txt"] : ["一.txt", "二.txt"]).map { name in
            let file = root.appending(path: name)
            try Data(name.utf8).write(to: file)
            return file
        }
        let store = Repository(root: root.appending(path: "library"))
        let record = try await store.publish(sources, name: nil, operation: "store")
        for file in record.entries {
            try await store.update(file.id, .tags([file.id.name]))
            try await store.update(file.id, .toggleFavorite)
        }
        let saved = try await store.records()
        return try XCTUnwrap(saved.first)
    }

    // Stop exactly at the filesystem boundary, then discard this repository.
    // The next actor has only the protected manifest and actual file bytes.
    private func interrupt(_ record: DocumentRecord, afterRemoval: Bool) async throws {
        let file = try XCTUnwrap(record.entries.first)
        let store = Repository(root: record.root) { url in
            if afterRemoval { try FileManager.default.removeItem(at: url) }
            throw Interruption.stopped
        }
        do {
            try await store.remove(file.id)
            XCTFail("The injected interruption was not reached")
        } catch Interruption.stopped {}
        let data = try Data(contentsOf: record.folder.appending(path: ".record"))
        let pending = try JSONDecoder().decode(DocumentRecord.self, from: data)
        XCTAssertEqual(pending.pendingRemoval, file.id.name)
        XCTAssertEqual(pending.names, record.names)
        XCTAssertEqual(pending.labels, record.labels)
        XCTAssertEqual(FileManager.default.fileExists(atPath: file.url.path), !afterRemoval)
    }

    func testInterruptionBeforeRemovalRestoresBothFilesAndTheirLabels() async throws {
        let record = try await batch()
        try await interrupt(record, afterRemoval: false)
        for _ in 0..<2 {
            let snapshot = try await Repository(root: record.root).inventory()
            XCTAssertEqual(snapshot.unreadable, 0)
            let restored = try XCTUnwrap(snapshot.records.first)
            XCTAssertNil(restored.pendingRemoval)
            XCTAssertEqual(restored.names, record.names)
            XCTAssertEqual(restored.labels, record.labels)
            for file in restored.files {
                XCTAssertEqual(try Data(contentsOf: file), Data(file.lastPathComponent.utf8))
            }
        }
    }

    func testInterruptionAfterRemovalFinalizesBeforeAnySiblingEdit() async throws {
        let record = try await batch()
        try await interrupt(record, afterRemoval: true)
        let removed = try XCTUnwrap(record.entries.first)
        let sibling = try XCTUnwrap(record.entries.last)
        let store = Repository(root: record.root)
        try await store.update(sibling.id, .opened(Date(timeIntervalSince1970: 123)))
        do {
            try await store.update(removed.id, .toggleFavorite)
            XCTFail("A stale edit revived a deleted entry")
        } catch is DocumentIssue {}
        let saved = try await Repository(root: record.root).records()
        let restored = try XCTUnwrap(saved.first)
        XCTAssertNil(restored.pendingRemoval)
        XCTAssertEqual(restored.names, [sibling.id.name])
        XCTAssertNil(restored.labels?[removed.id.name])
        XCTAssertEqual(restored.labels?[sibling.id.name]?.tags, sibling.labels.tags)
        XCTAssertEqual(restored.labels?[sibling.id.name]?.favorite, true)
        XCTAssertEqual(try Data(contentsOf: sibling.url), Data(sibling.id.name.utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: removed.url.path))
        let contents = try FileManager.default.contentsOfDirectory(atPath: record.folder.path)
        XCTAssertEqual(Set(contents), [".record", sibling.id.name])
    }

    func testLastFileIsRecoveredOrRemovedAccordingToItsPresence() async throws {
        for committed in [false, true] {
            let record = try await batch(single: true)
            try await interrupt(record, afterRemoval: committed)
            let listing = try await Repository(root: record.root).inventory()
            XCTAssertEqual(listing.unreadable, 0)
            XCTAssertEqual(listing.records.count, committed ? 0 : 1)
            XCTAssertEqual(FileManager.default.fileExists(atPath: record.folder.path), !committed)
        }
    }

    func testDamagedIntentNeverDeletesOrRewritesOtherData() async throws {
        var record = try await batch()
        let manifest = record.folder.appending(path: ".record")
        record.pendingRemoval = "../other"
        let damaged = try JSONEncoder().encode(record)
        try damaged.write(to: manifest, options: .atomic)
        let listing = try await Repository(root: record.root).inventory()
        XCTAssertEqual(listing.unreadable, 1)
        XCTAssertTrue(listing.records.isEmpty)
        XCTAssertEqual(try Data(contentsOf: manifest), damaged)
        for file in record.files {
            XCTAssertEqual(try Data(contentsOf: file), Data(file.lastPathComponent.utf8))
        }
    }

    func testUnlistedOlderCopyIsNeverSweptUpWithFinalFile() async throws {
        let record = try await batch(single: true)
        let file = try XCTUnwrap(record.entries.first)
        let other = record.folder.appending(path: "old.txt")
        let bytes = Data("Unlisted".utf8)
        try bytes.write(to: other)
        let store = Repository(root: record.root)
        do {
            try await store.remove(file.id)
            XCTFail("A row deletion would remove an unlisted sibling")
        } catch is DocumentIssue {}
        do {
            try await store.remove(record)
            XCTFail("A batch deletion would remove an unlisted sibling")
        } catch is DocumentIssue {}
        XCTAssertEqual(try Data(contentsOf: other), bytes)
        XCTAssertEqual(try Data(contentsOf: file.url), Data(file.id.name.utf8))
        let saved = try await store.records()
        XCTAssertEqual(saved.first?.names, record.names)
    }

    func testUninterruptedRemovalLeavesOnlyTheUnchangedSiblingThenNoBatch() async throws {
        let record = try await batch()
        let first = try XCTUnwrap(record.entries.first)
        let last = try XCTUnwrap(record.entries.last)
        let store = Repository(root: record.root)
        try await store.remove(first.id)
        let data = try Data(contentsOf: record.folder.appending(path: ".record"))
        let saved = try JSONDecoder().decode(DocumentRecord.self, from: data)
        XCTAssertNil(saved.pendingRemoval)
        XCTAssertEqual(saved.names, [last.id.name])
        XCTAssertEqual(saved.labels, [last.id.name: last.labels])
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.url.path))
        XCTAssertEqual(try Data(contentsOf: last.url), Data(last.id.name.utf8))
        try await store.remove(last.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: record.folder.path))
    }
}
#endif
