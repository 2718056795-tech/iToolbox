import Foundation
import XCTest
@testable import ToolboxCore

final class LibraryStorageTests: XCTestCase {
    private let fm = FileManager.default

    private func folder() throws -> URL {
        let url = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testManifestNamesCheckSeparatorsEvenInsideGraphemes() {
        for invalid in ["", ".", "..", ".\u{301}record", "../\u{301}outside", "a/\u{301}b", "a\0b"] {
            XCTAssertFalse(LibraryFile.validName(invalid), invalid)
        }
        for valid in ["文件.txt", "cafe\u{301}.txt", "🧑‍💻.md", "100%20.txt"] {
            XCTAssertTrue(LibraryFile.validName(valid), valid)
        }
    }

    func testDecodedHistoryUsesSubmissionLimitsWithoutSilentlyRepairingSavedTerms() throws {
        func decode(_ terms: [String]) throws -> LibrarySearchHistory {
            let bytes = try JSONEncoder().encode(["terms": terms])
            return try JSONDecoder().decode(LibrarySearchHistory.self, from: bytes)
        }
        XCTAssertTrue(try decode([]).isValid)
        XCTAssertTrue(try decode(["凭证", String(repeating: "a", count: 512)]).isValid)
        for terms in [[""], [" ABC "], ["ABC", "ａｂＣ"], ["换\n行"], [String(repeating: "字", count: 171)],
                      (0...LibrarySearchHistory.limit).map(String.init)] {
            let history = try decode(terms)
            XCTAssertFalse(history.isValid)
            XCTAssertEqual(history.terms, terms)
        }
    }

    func testMoveRequiresEveryListedFileAndExactlyOneManifest() throws {
        let root = try folder()
        let names = ["一.txt", "二.txt"]
        let first = root.appendingPathComponent(names[0])
        let manifest = root.appendingPathComponent(".record")
        XCTAssertNil(try LibraryStorage.type(at: first))
        try Data([1]).write(to: first)
        XCTAssertFalse(try LibraryStorage.matches(names, in: root, allowMissing: true))
        try Data([2]).write(to: manifest)
        XCTAssertFalse(try LibraryStorage.matches(names, in: root))
        XCTAssertTrue(try LibraryStorage.matches(names, in: root, allowMissing: true))
        try Data([3]).write(to: root.appendingPathComponent(names[1]))
        XCTAssertTrue(try LibraryStorage.matches(names, in: root))
        XCTAssertFalse(try LibraryStorage.matches(names + [names[0]], in: root))
        XCTAssertFalse(try LibraryStorage.matches(names + ["../other"], in: root, allowMissing: true))
        try Data([4]).write(to: root.appendingPathComponent(".extra"))
        XCTAssertFalse(try LibraryStorage.matches(names, in: root, allowMissing: true))
        XCTAssertEqual(try Data(contentsOf: first), Data([1]))
    }

    func testRejectsListedDirectoriesLinksAndLinkedBatchWithoutFollowingThem() throws {
        let root = try folder()
        let outside = try folder()
        let source = outside.appendingPathComponent("original.txt")
        let link = root.appendingPathComponent("file.txt")
        let names = [link.lastPathComponent]
        try Data([1]).write(to: source)
        try Data([2]).write(to: root.appendingPathComponent(".record"))
        try fm.createSymbolicLink(at: link, withDestinationURL: source)
        XCTAssertEqual(try LibraryStorage.type(at: link), .typeSymbolicLink)
        XCTAssertFalse(try LibraryStorage.matches(names, in: root, allowMissing: true))
        try fm.removeItem(at: link)
        try fm.createDirectory(at: link, withIntermediateDirectories: false)
        XCTAssertFalse(try LibraryStorage.matches(names, in: root, allowMissing: true))
        try fm.removeItem(at: link)
        try Data([3]).write(to: link)
        XCTAssertTrue(try LibraryStorage.matches(names, in: root))
        let alias = outside.appendingPathComponent("batch")
        try fm.createSymbolicLink(at: alias, withDestinationURL: root)
        XCTAssertFalse(try LibraryStorage.matches(names, in: alias))
        XCTAssertEqual(try Data(contentsOf: source), Data([1]))
    }

    func testSearchAndComparisonSkipSameNameReplacementUntilReload() throws {
        let root = try folder()
        let batch = UUID()
        let names = ["a.txt", "b.txt"]
        let first = root.appendingPathComponent(names[0])
        let replacement = Data("new".utf8)
        try Data([1]).write(to: root.appendingPathComponent(".record"))
        try Data("old".utf8).write(to: first)
        try replacement.write(to: root.appendingPathComponent(names[1]))
        func rows() throws -> [LibraryFile] {
            let snapshot = try XCTUnwrap(LibraryStorage.snapshot(names, in: root))
            return names.map { name in
                LibraryFile(id: .init(batch: batch, name: name, observed: snapshot.copy(name)),
                            url: root.appendingPathComponent(name), saved: Date(), operation: "store", labels: .init())
            }
        }
        let stale = try rows()
        try replacement.write(to: first, options: .atomic)
        let search = try LibrarySearch.search(stale, query: "new", scope: .contents)
        XCTAssertEqual(search.unreadable, 1)
        XCTAssertEqual(search.hits.map(\.id), [stale[1].id])
        let comparison = try LibraryDuplicates.scan(stale)
        XCTAssertEqual(comparison.skipped, [stale[0].id])
        XCTAssertTrue(comparison.groups.isEmpty)
        let refreshed = try rows()
        XCTAssertEqual(try LibrarySearch.search(refreshed, query: "new", scope: .contents).hits.count, 2)
        XCTAssertEqual(try LibraryDuplicates.scan(refreshed).groups.first?.files.count, 2)
    }

    func testHardLinksReplacementsAndLateArrivalsCannotBeSweptUp() throws {
        let root = try folder()
        let original = try folder().appendingPathComponent("original.txt")
        let file = root.appendingPathComponent("copy.txt")
        let manifest = root.appendingPathComponent(".record")
        try Data([1]).write(to: original)
        try Data([2]).write(to: manifest)
        try fm.linkItem(at: original, to: file)
        XCTAssertFalse(try LibraryStorage.matches(["copy.txt"], in: root))
        try fm.removeItem(at: file)
        try Data([3]).write(to: file)
        let old = try XCTUnwrap(LibraryStorage.snapshot(["copy.txt"], in: root))
        let version = try XCTUnwrap(old.files["copy.txt"])
        try Data([4]).write(to: file, options: .atomic)
        XCTAssertThrowsError(try LibraryStorage.unlinkFile(file, in: old.identity, matching: version))
        XCTAssertEqual(try Data(contentsOf: file), Data([4]))
        let extra = root.appendingPathComponent(".late")
        try Data([5]).write(to: extra)
        try fm.removeItem(at: file)
        try fm.removeItem(at: manifest)
        XCTAssertThrowsError(try LibraryStorage.removeEmpty(root, matching: old.identity))
        XCTAssertEqual(try Data(contentsOf: extra), Data([5]))
        XCTAssertEqual(try Data(contentsOf: original), Data([1]))
    }
}
