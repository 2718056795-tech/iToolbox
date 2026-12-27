import Foundation
import XCTest
@testable import ToolboxCore

final class ImportVersionTests: XCTestCase {
    private func directory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testSameNameSameSizeAndDateCannotSubstituteAnotherFile() async throws {
        let root = try directory()
        let output = try directory()
        let url = root.appendingPathComponent("same.txt")
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        func write(_ text: String) throws {
            try Data(text.utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        try write("old")
        let access = FileAccess(url: root)
        let item = ImportItem.inPlace(url, access: access, format: .documents)
        let selection = OpenedImport.Selection(at: url)
        try FileManager.default.moveItem(at: url, to: root.appendingPathComponent("old.txt"))
        try write("new")
        let staged = root.appendingPathComponent("provider-copy")
        try FileManager.default.copyItem(at: url, to: staged)
        for local in [nil, url, staged] as [URL?] {
            XCTAssertThrowsError(try selection.open(url, coordinated: local, format: .documents, access: access)) {
                XCTAssertTrue($0.localizedDescription.contains("更改"))
            }
        }
        do {
            _ = try await item.copy(into: output)
            XCTFail("Cannot read a replacement through the in-place import path")
        } catch let error as ImportFailure {
            XCTAssertTrue(error.localizedDescription.contains("更改"))
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
        let retry = ImportItem.inPlace(url, access: access, format: .documents)
        let copy = try await retry.copy(into: output)
        XCTAssertEqual(try Data(contentsOf: copy.url), Data("new".utf8))
    }

    func testInPlaceEditAndMissingFileAreRejectedBeforeDirectRead() throws {
        let url = try directory().appendingPathComponent("notes.txt")
        let missing = OpenedImport.Selection(at: url)
        try Data("one".utf8).write(to: url)
        XCTAssertThrowsError(try missing.prepared(at: url))
        let grant = FileAccess(url: url)
        XCTAssertThrowsError(try missing.open(url, format: .documents, access: grant))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: url.path)
        let selected = OpenedImport.Selection(at: url)
        let writer = try FileHandle(forWritingTo: url)
        try writer.write(contentsOf: Data("two".utf8))
        try writer.close()
        XCTAssertThrowsError(try selected.open(url, format: .documents, access: grant))
        XCTAssertThrowsError(try selected.open(url, coordinated: url, format: .documents, access: grant))
    }

    func testProviderSnapshotAndMaterializedPlaceholderKeepChosenName() throws {
        let root = try directory()
        let url = root.appendingPathComponent("notes.TXT")
        let staged = root.appendingPathComponent("provider-id")
        let bytes = Data("downloaded".utf8)
        let grant = FileAccess(url: root)
        let unavailable = OpenedImport.Selection(at: url)
        let pending = try unavailable.prepared(at: url)
        try bytes.write(to: staged)
        let download = try pending.open(url, coordinated: staged, format: .documents, access: grant)
        XCTAssertEqual(try Data(contentsOf: download.copy(into: root)), bytes)
        try bytes.write(to: url)
        let resident = OpenedImport.Selection(at: url)
        for selected in [resident, .placeholder] {
            for local in [nil, staged] as [URL?] {
                let input = try selected.open(url, coordinated: local, format: .documents, access: grant)
                XCTAssertEqual(input.name, "notes.TXT")
                let file = try input.copy(into: root)
                XCTAssertEqual(file.pathExtension, "txt")
                XCTAssertEqual(try Data(contentsOf: file), bytes)
            }
        }
        let ready = try OpenedImport.Selection.placeholder.prepared(at: url)
        try FileManager.default.moveItem(at: url, to: root.appendingPathComponent("original"))
        try bytes.write(to: url)
        XCTAssertThrowsError(try ready.open(url, coordinated: url, format: .documents, access: grant))
    }

    func testMaterializedFileStillCheckedAtEndOfCopy() throws {
        let url = try directory().appendingPathComponent("notes.txt")
        let output = try directory()
        try Data("short".utf8).write(to: url)
        let input = try OpenedImport.Selection.placeholder.open(url, coordinated: url, format: .documents,
                                                               access: FileAccess(url: url))
        let writer = try FileHandle(forWritingTo: url)
        try writer.seekToEnd()
        try writer.write(contentsOf: Data([1]))
        try writer.close()
        XCTAssertThrowsError(try input.copy(into: output))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
    }
}
