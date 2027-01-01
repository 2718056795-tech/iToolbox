#if canImport(iToolbox)
import Foundation
import XCTest
@testable import iToolbox

final class LibraryHistoryTests: XCTestCase {
    private func fixture() throws -> (Repository, URL, URL) {
        let job = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(job) }
        let source = job.appending(path: "原稿.txt")
        try Data("合成样本".utf8).write(to: source)
        let root = try DocumentDisk.directory(job.appending(path: "library"))
        return (Repository(root: root), root.appending(path: ".searches"), source)
    }

    func testUnreadableSearchesSurviveEditsUntilExplicitClear() async throws {
        let (store, history, source) = try fixture()
        let record = try await store.publish([source], name: nil, operation: "store")
        let manifest = record.folder.appending(path: ".record")
        let initial = try Data(contentsOf: manifest)
        let duplicate = try JSONEncoder().encode(["terms": ["ABC", "ａｂＣ"]])
        for bytes in [Data(), Data("{".utf8), duplicate, Data(repeating: 1, count: 64 * 1024 + 1)] {
            try bytes.write(to: history)
            do {
                _ = try await store.history()
                XCTFail("Unreadable history was treated as usable")
            } catch {}
            for edit in [Repository.HistoryEdit.submit("新词"), .remove("ABC")] {
                do {
                    try await store.changeHistory(edit)
                    XCTFail("An edit replaced unreadable history")
                } catch {}
            }
            XCTAssertEqual(try Data(contentsOf: history), bytes)
            try await store.changeHistory(.clear)
            XCTAssertFalse(FileManager.default.fileExists(atPath: history.path))
        }
        try await store.changeHistory(.submit("重新搜索"))
        let saved = try await Repository(root: record.root).history()
        XCTAssertEqual(saved.terms, ["重新搜索"])
        XCTAssertEqual(try Data(contentsOf: manifest), initial)
        XCTAssertEqual(try Data(contentsOf: record.files[0]), try Data(contentsOf: source))
    }

    func testClearingSearchesRefusesDirectoryAndLink() async throws {
        let (store, history, source) = try fixture()
        let fm = FileManager.default
        try fm.createSymbolicLink(at: history, withDestinationURL: source)
        do {
            try await store.changeHistory(.clear)
            XCTFail("A link was accepted as history")
        } catch is DocumentIssue {}
        XCTAssertEqual(try LibraryStorage.type(at: history), .typeSymbolicLink)
        try fm.removeItem(at: history)
        try fm.createDirectory(at: history, withIntermediateDirectories: false)
        let extra = history.appending(path: "未登记.txt")
        try Data([1]).write(to: extra)
        do {
            try await store.changeHistory(.clear)
            XCTFail("A history clear recursively removed a directory")
        } catch is DocumentIssue {}
        XCTAssertEqual(try Data(contentsOf: extra), Data([1]))
        XCTAssertEqual(try Data(contentsOf: source), Data("合成样本".utf8))
    }

    func testOldHistoryConfirmationCannotClearAReplacement() async throws {
        let (store, history, _) = try fixture()
        try await store.changeHistory(.submit("旧词"))
        let old = try await store.historyConfirmation()
        let replacement = try JSONEncoder().encode(["terms": ["新词"]])
        try replacement.write(to: history, options: .atomic)
        do {
            try await store.changeHistory(.clear, confirmed: old)
            XCTFail("Cleared a replacement history")
        } catch is DocumentIssue {}
        XCTAssertEqual(try Data(contentsOf: history), replacement)
        let refreshed = try await store.historyConfirmation()
        try await store.changeHistory(.clear, confirmed: refreshed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: history.path))
    }

    func testRetryAfterFirstWriteClearsOnlyRemainingActivityInTrashAndPreservesLabels() async throws {
        let (store, _, source) = try fixture()
        let batch = try await store.publish([source, source], name: nil, operation: "store")
        for row in batch.entries {
            try await store.update(row.id, .opened(Date(timeIntervalSince1970: 10)))
            try await store.update(row.id, .tags(["保留"]))
            try await store.update(row.id, .toggleFavorite)
        }
        try await store.moveToTrash(batch.entries[0])
        let checked = try await store.clearance(includingSignatures: false)
        do {
            try await store.clearRecent(confirmed: checked) { throw CocoaError(.fileWriteOutOfSpace) }
            XCTFail("Expected an interruption after the first write")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileWriteOutOfSpace) }
        let reopened = Repository(root: batch.root)
        let active = try await reopened.records()
        let trash = try await reopened.inventory(inTrash: true)
        let removed = try XCTUnwrap(trash.records.first)
        XCTAssertNil(active.first?.entries.first?.labels.lastOpened)
        XCTAssertNotNil(removed.entries.first?.labels.lastOpened)
        let retry = try await reopened.clearance(includingSignatures: false)
        try await reopened.clearRecent(confirmed: retry)
        try await reopened.restore(removed)
        let files = try await reopened.records().flatMap(\.entries)
        XCTAssertEqual(files.count, 2)
        for file in files {
            XCTAssertEqual(file.labels, LibraryLabels(favorite: true, tags: ["保留"]))
            XCTAssertEqual(try Data(contentsOf: file.url), try Data(contentsOf: source))
        }
    }

    func testUnreadableBatchStopsClearBeforeWritingAnyRecentActivity() async throws {
        let (store, _, source) = try fixture()
        let batch = try await store.publish([source], name: nil, operation: "store")
        let older = try await store.publish([source], name: nil, operation: "store")
        try await store.update(batch.entries[0].id, .opened(Date(timeIntervalSince1970: 20)))
        try await store.moveToTrash(older)
        let bin = try await store.inventory(inTrash: true)
        let damaged = try XCTUnwrap(bin.records.first).folder.appending(path: ".record")
        try Data([1]).write(to: damaged)
        let manifest = batch.folder.appending(path: ".record")
        let before = try Data(contentsOf: manifest)
        do {
            try await store.clearRecent()
            XCTFail("A partial clear went unreported")
        } catch is DocumentIssue {}
        XCTAssertEqual(try Data(contentsOf: manifest), before)
        XCTAssertEqual(try Data(contentsOf: damaged), Data([1]))
    }
}
#endif
