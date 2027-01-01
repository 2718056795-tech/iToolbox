import Foundation
import XCTest
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
@testable import ToolboxCore

final class FilteredFolderTests: XCTestCase {
    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testFormatsAndNaturalOrderWithoutOpeningFiles() throws {
        let root = try directory()
        // Content is intentionally empty. A listing must not require downloading a cloud file.
        for name in ["part10.pdf", "part2.PDF", "part1.txt", "part3.srt", "part4.VTT", "part5.pdf.zip", ".hidden.pdf"] {
            try Data().write(to: root.appendingPathComponent(name))
        }
        let folder = FilteredFolder(url: root)
        XCTAssertEqual(try folder.files(matching: .pdf).map(\.lastPathComponent), ["part2.PDF", "part10.pdf"])
        XCTAssertEqual(try folder.files(matching: .documents).map(\.lastPathComponent),
                       ["part1.txt", "part2.PDF", "part10.pdf"])
        XCTAssertEqual(try folder.files(matching: .subtitles).map(\.lastPathComponent), ["part3.srt", "part4.VTT"])
    }

    func testCheckedZIPRejectsSameSizeReplacementButRetainsOrderAndFreshSelection() async throws {
        let root = try directory()
        let output = try directory()
        let folder = FilteredFolder(url: root)
        let first = root.appendingPathComponent("归档 1.zip")
        let second = root.appendingPathComponent("归档 2.zip")
        let manager = FileManager.default
        func write(_ text: String, to file: URL) throws {
            try Data().write(to: file)
            let handle = try FileHandle(forWritingTo: file)
            var archive = OfficeArchive(file: handle)
            try archive.add("note.txt", text)
            try archive.finish()
            try handle.close()
            let date = Date(timeIntervalSince1970: 1_600_000_000)
            try manager.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        }
        try write("A", to: first)
        try write("B", to: second)
        let listed = try folder.files(matching: .zipArchive)
        XCTAssertEqual(listed.map(\.lastPathComponent), ["归档 1.zip", "归档 2.zip"])
        let keep = await folder.check(listed[1])
        let selected = await folder.check(listed[0])
        let old = root.appendingPathComponent("previous")
        try manager.moveItem(at: first, to: old)
        try write("C", to: first)
        XCTAssertEqual(try Data(contentsOf: first).count, try Data(contentsOf: old).count)
        let items = await ImportItem.checked([keep, selected], format: .zipArchive, in: folder)
        XCTAssertEqual(items.map(\.name), ["归档 2.zip", "归档 1.zip"])
        do {
            _ = try await items[1].copy(into: output)
            XCTFail("The checked entry was replaced before confirmation")
        } catch let error as ImportFailure {
            XCTAssertTrue(error.localizedDescription.contains("更改"))
        }
        XCTAssertTrue(try manager.contentsOfDirectory(atPath: output.path).isEmpty)

        // A deliberate recheck adopts the replacement. Both temporary
        // selections must still work if the host removes the folder contents.
        let rechecked = await folder.check(first)
        let retry = await ImportItem.checked([rechecked], format: .zipArchive, in: folder)
        try manager.removeItem(at: first)
        try manager.removeItem(at: second)
        for (item, expected) in [(items[0], "B"), (retry[0], "C")] {
            let copy = try await item.copy(into: output)
            let member = try OfficeText.archiveMember(Data(contentsOf: copy.url), name: "note.txt")
            XCTAssertEqual(member, Data(expected.utf8))
        }
    }

    func testCheckedMissingFileOrLinkCannotBecomeAValidSelectionAtConfirmation() async throws {
        let root = try directory()
        let output = try directory()
        let folder = FilteredFolder(url: root)
        let path = root.appendingPathComponent("test.txt")
        let other = root.appendingPathComponent("other.txt")
        let missing = await folder.check(path)
        try Data("original".utf8).write(to: other)
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: other)
        let link = await folder.check(path)
        try FileManager.default.removeItem(at: path)
        try Data("replacement".utf8).write(to: path)
        let items = await ImportItem.checked([missing, link], format: .documents, in: folder)
        XCTAssertEqual(items.count, 2)
        for item in items {
            do {
                _ = try await item.copy(into: output)
                XCTFail("Accepted a later occupant")
            } catch is ImportFailure {}
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
    }

    func testDownloadFinishedBeforeConfirmationPinsTheMaterializedTemporaryFile() async throws {
        let root = try directory()
        let folder = FilteredFolder(url: root)
        let file = root.appendingPathComponent("cloud.txt")
        let waiting = FilteredFolder.Choice(url: file, snapshot: .placeholder)
        let downloaded = Data("downloaded".utf8)
        try downloaded.write(to: file)
        let confirmed = await ImportItem.checked([waiting], format: .documents, in: folder)
        try FileManager.default.removeItem(at: file)
        try Data("other file".utf8).write(to: file)
        let copy = try await XCTUnwrap(confirmed.first).copy(into: directory())
        XCTAssertEqual(try Data(contentsOf: copy.url), downloaded)
    }

    func testCheckedFolderRespectsHandleBudgetAndCancellation() async throws {
        let root = try directory()
        let folder = FilteredFolder(url: root)
        let url = root.appendingPathComponent("page.txt")
        try Data([1]).write(to: url)
        let file = await folder.check(url)
        let files = Array(repeating: file, count: 501)
        let batch = await ImportItem.checked(files, format: .documents, in: folder)
        XCTAssertEqual(batch.count, files.count)
        for item in [try XCTUnwrap(batch.first), try XCTUnwrap(batch.last)] {
            do {
                _ = try await item.copy(into: root)
                XCTFail("Over-budget confirmation must reject the batch")
            } catch let error as ImportFailure {
                XCTAssertTrue(error.localizedDescription.contains("501"))
            }
        }
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await ImportItem.checked([file], format: .documents, in: folder).count
        }.value
        XCTAssertEqual(cancelled, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["page.txt"])
    }

    func testCheckedItemsKeepFolderGrantThroughTheLastRead() async throws {
        let root = try directory()
        let output = try directory()
        let file = root.appendingPathComponent("selected.txt")
        let data = Data("selected bytes".utf8)
        try data.write(to: file)
        weak var grant: FileAccess?
        func confirm() async -> [ImportItem] {
            let folder = FilteredFolder(url: root)
            grant = folder.access
            let choice = await folder.check(file)
            return await ImportItem.checked([choice], format: .documents, in: folder)
        }
        var batch = await confirm()
        XCTAssertNotNil(grant)
        try FileManager.default.removeItem(at: file)
        let copy = try await XCTUnwrap(batch.first).copy(into: output)
        XCTAssertEqual(try Data(contentsOf: copy.url), data)
        batch.removeAll()
        XCTAssertNil(grant)
    }

    func testSkipsDirectoriesSymlinksBrokenLinksAndPipes() throws {
        let root = try directory()
        let other = try directory()
        let nested = root.appendingPathComponent("folder.pdf", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: nested, withIntermediateDirectories: false)
        try Data([1]).write(to: nested.appendingPathComponent("nested.pdf"))
        let external = other.appendingPathComponent("external.pdf")
        try Data([2]).write(to: external)
        try manager.createSymbolicLink(at: root.appendingPathComponent("external-link.pdf"), withDestinationURL: external)
        try manager.createSymbolicLink(at: root.appendingPathComponent("folder-link.pdf"), withDestinationURL: other)
        try manager.createSymbolicLink(at: root.appendingPathComponent("missing.pdf"),
                                       withDestinationURL: root.appendingPathComponent("gone"))
        XCTAssertEqual(mkfifo(root.appendingPathComponent("pipe.pdf").path, 0o600), 0)
        XCTAssertTrue(try FilteredFolder(url: root).files(matching: .pdf).isEmpty)
    }

    func testInvalidRootsAndRereadingAfterChange() throws {
        let root = try directory()
        let folder = FilteredFolder(url: root)
        XCTAssertTrue(try folder.files(matching: .pdf).isEmpty)
        let file = root.appendingPathComponent("added.pdf")
        try Data([1]).write(to: file)
        XCTAssertEqual(try folder.files(matching: .pdf).map(\.lastPathComponent), ["added.pdf"])
        XCTAssertThrowsError(try FilteredFolder(url: file).files(matching: .pdf))
        let remote = try XCTUnwrap(URL(string: "https://example.invalid/documents"))
        XCTAssertThrowsError(try FilteredFolder(url: remote).files(matching: .pdf))
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try FilteredFolder(url: file).files(matching: .pdf))
        XCTAssertTrue(try folder.files(matching: .pdf).isEmpty)
    }

    #if canImport(UniformTypeIdentifiers)
    func testMediaFormatsRemainSeparate() throws {
        let root = try directory()
        for name in ["sound.m4a", "movie.mp4", "photo.jpg", "text.txt"] {
            try Data().write(to: root.appendingPathComponent(name))
        }
        let folder = FilteredFolder(url: root)
        XCTAssertEqual(try folder.files(matching: .images).map(\.lastPathComponent), ["photo.jpg"])
        XCTAssertEqual(try folder.files(matching: .movies).map(\.lastPathComponent), ["movie.mp4"])
        XCTAssertEqual(try folder.files(matching: .audiovisual).map(\.lastPathComponent), ["movie.mp4", "sound.m4a"])
    }
    #endif
}
