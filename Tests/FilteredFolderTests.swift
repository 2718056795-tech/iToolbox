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
