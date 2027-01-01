#if canImport(iToolbox)
import Foundation
import XCTest
@testable import iToolbox

final class LibraryTrashTests: XCTestCase {
    private enum Interruption: Error { case stopped }

    private func fixture(single: Bool = false) async throws -> (store: Repository, batch: DocumentRecord, source: URL) {
        let job = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(job) }
        let source = job.appending(path: "原稿.txt")
        try Data("合成正文".utf8).write(to: source)
        let store = Repository(root: job.appending(path: "copies"))
        let batch = try await store.publish(single ? [source] : [source, source], name: nil, operation: "store")
        return (store, batch, source)
    }

    private func expectFailure(_ operation: () async throws -> Void) async {
        do {
            try await operation()
            XCTFail("An unsafe or stale action succeeded")
        } catch {}
    }

    func testSingleCopyRestoresOnceWithLatestLabelsAndNoClearedActivity() async throws {
        let (store, batch, source) = try await fixture()
        let first = try XCTUnwrap(batch.entries.first)
        let sibling = try XCTUnwrap(batch.entries.last)
        try await store.update(first.id, .tags(["发票"]))
        try await store.update(first.id, .toggleFavorite)
        try await store.update(first.id, .opened(Date(timeIntervalSince1970: 100)))
        try await store.moveToTrash(first)
        let open = try await store.records()
        XCTAssertEqual(open.flatMap(\.entries).map(\.id), [sibling.id])
        try await store.update(sibling.id, .tags(["新标签"]))
        let trash = try await store.inventory(inTrash: true)
        let removed = try XCTUnwrap(trash.records.first)
        XCTAssertNotEqual(removed.id, batch.id)
        XCTAssertEqual(removed.names, [first.id.name])
        XCTAssertEqual(removed.date, batch.date)
        XCTAssertEqual(removed.operation, batch.operation)
        XCTAssertNotNil(removed.entries.first?.labels.lastOpened)
        XCTAssertEqual(try Data(contentsOf: removed.files[0]), try Data(contentsOf: source))
        try await store.clearRecent()
        try await store.restore(removed)
        await expectFailure { try await store.restore(removed) }
        await expectFailure { try await store.remove(removed, inTrash: true) }
        let reopened = Repository(root: batch.root)
        let items = try await reopened.records().flatMap(\.entries)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items.first { $0.id == sibling.id }?.labels.tags, ["新标签"])
        XCTAssertEqual(items.first { $0.id.name == first.id.name }?.labels, LibraryLabels(favorite: true, tags: ["发票"]))
        for item in items { XCTAssertEqual(try Data(contentsOf: item.url), Data("合成正文".utf8)) }
        let empty = try await reopened.inventory(inTrash: true)
        XCTAssertTrue(empty.records.isEmpty)
        XCTAssertEqual(try Data(contentsOf: source), Data("合成正文".utf8))
    }

    func testInterruptedMoveRecoversExactlyOneOwnerInEitherReadOrder() async throws {
        for stage in [Repository.TrashCheckpoint.prepared, .moved] {
            for readTrashFirst in [true, false] {
                let (store, batch, source) = try await fixture()
                let first = try XCTUnwrap(batch.entries.first)
                let sibling = try XCTUnwrap(batch.entries.last)
                try await store.update(first.id, .tags(["甲"]))
                try await store.update(sibling.id, .tags(["乙"]))
                do {
                    try await store.moveToTrash(first) { if $0 == stage { throw Interruption.stopped } }
                    XCTFail("Expected simulated interruption")
                } catch Interruption.stopped {}
                for _ in 0..<2 {
                    let reopened = Repository(root: batch.root)
                    let a = try await reopened.inventory(inTrash: readTrashFirst)
                    let b = try await reopened.inventory(inTrash: !readTrashFirst)
                    let active = readTrashFirst ? b : a
                    let trash = readTrashFirst ? a : b
                    XCTAssertEqual(active.unreadable + trash.unreadable, 0)
                    XCTAssertEqual(active.records.map(\.names), [stage == .moved ? [sibling.id.name] : batch.names])
                    XCTAssertEqual(trash.records.map(\.names), stage == .moved ? [[first.id.name]] : [])
                    let records = active.records + trash.records
                    XCTAssertTrue(records.allSatisfy { $0.pendingRemoval == nil })
                    let files = records.flatMap(\.entries)
                    XCTAssertEqual(files.count, 2)
                    XCTAssertEqual(files.first { $0.id.name == first.id.name }?.labels.tags, ["甲"])
                    XCTAssertEqual(files.first { $0.id == sibling.id }?.labels.tags, ["乙"])
                    for file in files { XCTAssertEqual(try Data(contentsOf: file.url), try Data(contentsOf: source)) }
                }
            }
        }
    }

    func testWholeBatchAndLastCopyKeepOriginalManifestAndRefuseDestinationCollision() async throws {
        for single in [true, false] {
            let (store, batch, source) = try await fixture(single: single)
            let manifest = batch.folder.appending(path: ".record")
            let bytes = try Data(contentsOf: manifest)
            if single { try await store.moveToTrash(try XCTUnwrap(batch.entries.first)) }
            else { try await store.moveToTrash(batch) }
            let active = try await store.records()
            XCTAssertTrue(active.isEmpty)
            let listing = try await store.inventory(inTrash: true)
            let trashed = try XCTUnwrap(listing.records.first)
            XCTAssertEqual(trashed.id, batch.id)
            XCTAssertEqual(try Data(contentsOf: trashed.folder.appending(path: ".record")), bytes)
            let conflict = Data("不同的内容".utf8)
            try conflict.write(to: batch.folder)
            await expectFailure { try await store.restore(trashed) }
            XCTAssertEqual(try Data(contentsOf: batch.folder), conflict)
            try FileManager.default.removeItem(at: batch.folder)
            try await store.restore(trashed)
            XCTAssertEqual(try Data(contentsOf: manifest), bytes)
            for file in batch.files { XCTAssertEqual(try Data(contentsOf: file), try Data(contentsOf: source)) }
        }
    }

    func testStaleBatchAndPurgeCannotRemoveSurvivingSiblingOrOriginal() async throws {
        let (store, batch, source) = try await fixture()
        try await store.moveToTrash(try XCTUnwrap(batch.entries.first))
        await expectFailure { try await store.remove(batch) }
        await expectFailure { try await store.moveToTrash(batch) }
        let listing = try await store.inventory(inTrash: true)
        let trashed = try XCTUnwrap(listing.records.first)
        try await store.remove(trashed, inTrash: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: trashed.folder.path))
        XCTAssertEqual(try Data(contentsOf: batch.files[1]), try Data(contentsOf: source))
        try await store.moveToTrash(try XCTUnwrap(batch.entries.last))
        try await store.clear()
        XCTAssertFalse(FileManager.default.fileExists(atPath: batch.root.path))
        XCTAssertEqual(try Data(contentsOf: source), Data("合成正文".utf8))
    }

    func testUnlistedFilesAndLinkedTrashStopMoveWithoutTouchingSources() async throws {
        let (store, batch, source) = try await fixture()
        let fm = FileManager.default
        let alias = batch.root.appending(path: ".trash")
        try fm.createSymbolicLink(at: alias, withDestinationURL: source.deletingLastPathComponent())
        await expectFailure { try await store.moveToTrash(batch) }
        await expectFailure { try await store.moveToTrash(batch.entries[0]) }
        try fm.removeItem(at: alias)
        let extra = batch.folder.appending(path: "未登记.txt")
        try Data([7]).write(to: extra)
        await expectFailure { try await store.moveToTrash(batch) }
        await expectFailure { try await store.moveToTrash(batch.entries[0]) }
        await expectFailure { try await store.remove(batch.entries[0].id) }
        await expectFailure { try await store.clear() }
        XCTAssertEqual(try Data(contentsOf: extra), Data([7]))
        for file in batch.files { XCTAssertEqual(try Data(contentsOf: file), try Data(contentsOf: source)) }
    }

    func testSameNameSizeAndTimestampReplacementInvalidatesEveryCopyConfirmation() async throws {
        for inTrash in [false, true] {
            let (store, batch, source) = try await fixture()
            if inTrash { try await store.moveToTrash(batch) }
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            let listed = try await store.inventory(inTrash: inTrash)
            let file = try XCTUnwrap(listed.records.first?.files.first)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
            let refreshed = try await store.inventory(inTrash: inTrash)
            let old = try XCTUnwrap(refreshed.records.first)
            let row = old.entries[0]
            let all = try await store.clearance(includingSignatures: true)
            let recent = try await store.clearance(includingSignatures: false)
            let manifest = old.folder.appending(path: ".record")
            let before = try Data(contentsOf: manifest)
            let replacement = Data("替换正文".utf8)
            XCTAssertEqual(replacement.count, try Data(contentsOf: source).count)
            try replacement.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
            if inTrash {
                await expectFailure { try await store.restore(old) }
            } else {
                for edit in [Repository.Edit.tags(["过期"]), .toggleFavorite, .opened(Date()), .forget] {
                    await expectFailure { try await store.update(row.id, edit) }
                }
                await expectFailure { try await store.remove(row.id, saved: row.saved) }
                await expectFailure { try await store.moveToTrash(row) }
                await expectFailure { try await store.moveToTrash(old) }
            }
            await expectFailure { try await store.remove(old, inTrash: inTrash) }
            await expectFailure { try await store.clear(confirmed: all) }
            await expectFailure { try await store.clearRecent(confirmed: recent) }
            XCTAssertEqual(try Data(contentsOf: manifest), before)
            XCTAssertEqual(try Data(contentsOf: file), replacement)
            XCTAssertEqual(try Data(contentsOf: old.files[1]), Data("合成正文".utf8))
            XCTAssertEqual(try Data(contentsOf: source), Data("合成正文".utf8))
            let latest = try await store.inventory(inTrash: inTrash)
            try await store.remove(try XCTUnwrap(latest.records.first), inTrash: inTrash)
            XCTAssertFalse(FileManager.default.fileExists(atPath: old.folder.path))
        }
    }

    func testMissingCopyCannotReappearUnderAnOldConfirmation() async throws {
        let (store, batch, source) = try await fixture(single: true)
        let file = batch.files[0]
        try FileManager.default.removeItem(at: file)
        await expectFailure { try await store.remove(batch) }
        let listing = try await store.records()
        let missing = try XCTUnwrap(listing.first)
        try Data([7]).write(to: file)
        await expectFailure { try await store.update(missing.entries[0].id, .toggleFavorite) }
        await expectFailure { try await store.remove(missing.entries[0].id) }
        await expectFailure { try await store.remove(missing) }
        XCTAssertEqual(try Data(contentsOf: file), Data([7]))
        try FileManager.default.removeItem(at: file)
        let refreshed = try await store.records()
        try await store.remove(try XCTUnwrap(refreshed.first).entries[0].id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: batch.folder.path))
        XCTAssertEqual(try Data(contentsOf: source), Data("合成正文".utf8))
    }

    func testReplacementAtPreparedCheckpointIsNotMovedAndCanBeReopened() async throws {
        let (store, batch, source) = try await fixture()
        let row = batch.entries[0]
        await expectFailure {
            try await store.moveToTrash(row) { stage in
                if stage == .prepared { try Data([9]).write(to: row.url, options: .atomic) }
            }
        }
        let reopened = Repository(root: batch.root)
        let active = try await reopened.inventory()
        let trash = try await reopened.inventory(inTrash: true)
        XCTAssertEqual(active.unreadable + trash.unreadable, 0)
        XCTAssertEqual(active.records.first?.names, batch.names)
        XCTAssertTrue(trash.records.isEmpty)
        XCTAssertEqual(try Data(contentsOf: row.url), Data([9]))
        XCTAssertEqual(try Data(contentsOf: batch.files[1]), try Data(contentsOf: source))
    }

    func testClearAndRestoreRefuseLinkedParentAndUnlistedChildrenBeforeWriting() async throws {
        let (store, batch, source) = try await fixture()
        let fm = FileManager.default
        try await store.update(batch.entries[1].id, .opened(Date()))
        try await store.moveToTrash(batch.entries[0])
        let trash = try await store.inventory(inTrash: true)
        let removed = try XCTUnwrap(trash.records.first)
        let manifest = batch.folder.appending(path: ".record")
        let before = try Data(contentsOf: manifest)
        let parked = source.deletingLastPathComponent().appending(path: "parked")
        try fm.moveItem(at: removed.root, to: parked)
        try fm.createSymbolicLink(at: removed.root, withDestinationURL: parked)
        await expectFailure { try await store.restore(removed) }
        await expectFailure { try await store.clearRecent() }
        await expectFailure { try await store.clear() }
        XCTAssertEqual(try LibraryStorage.type(at: removed.root), .typeSymbolicLink)
        try fm.removeItem(at: removed.root)
        try fm.moveItem(at: parked, to: removed.root)
        for folder in [batch.root, removed.root, removed.folder] {
            let extra = folder.appending(path: ".unlisted")
            try Data([3]).write(to: extra)
            if folder == removed.folder { await expectFailure { try await store.restore(removed) } }
            await expectFailure { try await store.clearRecent() }
            await expectFailure { try await store.clear() }
            XCTAssertEqual(try Data(contentsOf: extra), Data([3]))
            XCTAssertEqual(try Data(contentsOf: manifest), before)
            XCTAssertEqual(try Data(contentsOf: removed.files[0]), try Data(contentsOf: source))
            try fm.removeItem(at: extra)
        }
        try await store.restore(removed)
        let active = try await store.records()
        XCTAssertEqual(active.flatMap(\.files).count, 2)
    }

    func testCancelledClearLeavesBothLocationsIntactAndCanBeRetried() async throws {
        let (store, batch, source) = try await fixture()
        try await store.moveToTrash(batch.entries[0])
        let trash = try await store.inventory(inTrash: true)
        let removed = try XCTUnwrap(trash.records.first)
        let checked = try await store.clearance(includingSignatures: true)
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await store.clear(confirmed: checked)
        }
        do {
            try await cancelled.value
            XCTFail("Cancelled clear was committed")
        } catch is CancellationError {}
        XCTAssertEqual(try Data(contentsOf: batch.files[1]), try Data(contentsOf: source))
        XCTAssertEqual(try Data(contentsOf: removed.files[0]), try Data(contentsOf: source))
        try await store.clear(confirmed: checked)
        XCTAssertFalse(FileManager.default.fileExists(atPath: batch.root.path))
        XCTAssertEqual(try Data(contentsOf: source), Data("合成正文".utf8))
    }

    func testListedNameReplacedByDirectoryCannotBeDeletedOrMovedAsAFile() async throws {
        let (store, batch, source) = try await fixture(single: true)
        let target = try XCTUnwrap(batch.files.first)
        let fm = FileManager.default
        try fm.removeItem(at: target)
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        let child = target.appending(path: "保留.txt")
        try Data([8]).write(to: child)
        await expectFailure { try await store.remove(batch) }
        await expectFailure { try await store.moveToTrash(batch) }
        XCTAssertEqual(try Data(contentsOf: child), Data([8]))
        XCTAssertEqual(try Data(contentsOf: source), Data("合成正文".utf8))
    }
}
#endif
