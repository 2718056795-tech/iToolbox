#if os(iOS) && canImport(iToolbox)
import Darwin
import Foundation
import UIKit
import XCTest
@testable import iToolbox

final class InPlaceImportVersionTests: XCTestCase {
    // A tmp or Inbox fixture would only test the pinned-descriptor branch.
    private func directory() throws -> URL {
        let root = URL.cachesDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    func testPickerAndFolderRejectReplacementThenReadFreshSelection() async throws {
        let root = try directory()
        let output = try directory()
        let folder = FilteredFolder(url: root)
        let attributes: [FileAttributeKey: Any] = [.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)]
        let bounds = CGRect(x: 0, y: 0, width: 64, height: 64)
        let pdf = UIGraphicsPDFRenderer(bounds: bounds).pdfData { page in
            page.beginPage()
            page.cgContext.fill(bounds)
        }
        let image = UIGraphicsImageRenderer(bounds: bounds).pngData { context in
            context.fill(bounds)
        }
        let samples: [(ImportFormat, String, Data)] = [
            (.documents, "same.txt", Data("first".utf8)), (.pdf, "same.pdf", pdf), (.images, "same.png", image)
        ]
        for (format, name, bytes) in samples {
            let url = root.appendingPathComponent(name)
            try bytes.write(to: url)
            try FileManager.default.setAttributes(attributes, ofItemAtPath: url.path)
            let direct = try XCTUnwrap(ImportItem.documents([url], format: format).first)
            let listed = ImportItem.selected(url, in: folder, format: format)
            let checked = await folder.check(url)
            try FileManager.default.moveItem(at: url, to: root.appendingPathComponent("previous-" + name))
            // Even equal size and mtime must not allow a replacement inode.
            let replacement = format == .documents ? Data("other".utf8) : bytes
            try replacement.write(to: url)
            try FileManager.default.setAttributes(attributes, ofItemAtPath: url.path)
            let confirmed = await ImportItem.checked([checked], format: format, in: folder)
            for item in [direct, listed, try XCTUnwrap(confirmed.first)] {
                do {
                    _ = try await item.copy(into: output)
                    XCTFail("Imported a different file from the same path")
                } catch let error as ImportFailure {
                    XCTAssertTrue(error.localizedDescription.contains("更改"))
                }
            }
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
            let fresh = try await ImportItem.document(url, format: format).copy(into: output)
            XCTAssertEqual(fresh.name, name)
            XCTAssertEqual(try Data(contentsOf: fresh.url), replacement)
            try FileManager.default.removeItem(at: fresh.url)
            let rechecked = await folder.check(url)
            let retry = await ImportItem.checked([rechecked], format: format, in: folder)
            let newCopy = try await XCTUnwrap(retry.first).copy(into: output)
            XCTAssertEqual(try Data(contentsOf: newCopy.url), replacement)
            try FileManager.default.removeItem(at: newCopy.url)
        }
    }

    func testNotesCopyFailureSwitchesOnlyOnExplicitReopen() async throws {
        let root = try directory()
        let output = try directory()
        let file = root.appendingPathComponent("note.txt")
        let bytes = Data("second choice".utf8)
        for state in ["missing", "empty", "disappeared"] {
            var picker = PickerTransfer()
            let firstCopy = picker.begin(.documents, folder: false)
            XCTAssertTrue(firstCopy, state)
            XCTAssertFalse(ImportFormat.documents.showsOpenButton(
                folder: false, multiple: false, singleTap: false, copying: firstCopy, noteOpening: .tap), state)
            XCTAssertTrue(ImportFormat.documents.showsOpenButton(
                folder: false, multiple: false, singleTap: false, copying: firstCopy), state)
            if state != "missing" { try (state == "empty" ? Data() : bytes).write(to: file) }
            let selected = try XCTUnwrap(picker.capture([file], format: .documents).first)
            if state == "disappeared" { try FileManager.default.removeItem(at: file) }
            do {
                _ = try await selected.copy(into: output)
                XCTFail("Read a missing or empty document")
            } catch ImportFailure.empty {
                XCTAssertEqual(state, "empty")
            } catch ImportFailure.unavailable {
                XCTAssertNotEqual(state, "empty")
            }
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
            try bytes.write(to: file)
            let copying = picker.begin(.documents, folder: false)
            XCTAssertFalse(copying, state)
            XCTAssertTrue(ImportFormat.documents.showsOpenButton(
                folder: false, multiple: false, singleTap: false, copying: copying))
            XCTAssertTrue(ImportFormat.documents.showsOpenButton(
                folder: false, multiple: false, singleTap: false, copying: copying, noteOpening: .tap))
            let retry = try XCTUnwrap(picker.capture([file], format: .documents).first)
            let result = try await retry.copy(into: output)
            XCTAssertEqual(try Data(contentsOf: result.url), bytes)
            XCTAssertTrue(picker.begin(.documents, folder: false), state)
            try FileManager.default.removeItem(at: result.url)
            try FileManager.default.removeItem(at: file)
        }
    }

    func testCheckedPlaceholderCanDownloadThenRejectALaterReplacement() async throws {
        let root = try directory()
        let output = try directory()
        let url = root.appendingPathComponent("download.txt")
        let folder = FilteredFolder(url: root)
        var info = stat()
        info.st_flags = UInt32(SF_DATALESS)
        info.st_size = 5
        let pending = FilteredFolder.Choice(url: url, snapshot: .init(metadata: info))
        let beforeDownload = await ImportItem.checked([pending], format: .documents, in: folder)
        try Data("first".utf8).write(to: url)
        let afterDownload = await ImportItem.checked([pending], format: .documents, in: folder)
        let copy = try await XCTUnwrap(beforeDownload.first).copy(into: output)
        XCTAssertEqual(try Data(contentsOf: copy.url), Data("first".utf8))
        try FileManager.default.moveItem(at: url, to: root.appendingPathComponent("old"))
        try Data("other".utf8).write(to: url)
        do {
            _ = try await XCTUnwrap(afterDownload.first).copy(into: output)
            XCTFail("A completed download must have a pinned version")
        } catch let error as ImportFailure {
            XCTAssertTrue(error.localizedDescription.contains("更改"))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), [copy.url.lastPathComponent])
    }

    func testDatalessMetadataDoesNotPinPlaceholderInode() throws {
        let root = try directory()
        let url = root.appendingPathComponent("cloud.txt")
        let payload = Data("materialized".utf8)
        var info = stat()
        info.st_flags = UInt32(SF_DATALESS)
        info.st_size = off_t(payload.count)
        let selection = OpenedImport.Selection(metadata: info)
        try payload.write(to: url)
        let input = try selection.open(url, coordinated: url, format: .documents, access: FileAccess(url: url))
        let copy = try input.copy(into: root)
        XCTAssertEqual(try Data(contentsOf: copy), payload)
    }
}
#endif
