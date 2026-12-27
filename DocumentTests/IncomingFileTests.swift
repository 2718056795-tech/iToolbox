#if os(iOS) && canImport(iToolbox)
import Foundation
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import iToolbox

final class IncomingFileTests: XCTestCase {
    func testGuestInboxOutsideTemporaryRootsPinsTheSelectedFile() async throws {
        // Use an isolated cache directory so the TMPDIR shortcut cannot
        // accidentally make an unrecognized <bundle>-Inbox test pass.
        let root = URL.cachesDirectory.appending(path: UUID().uuidString)
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let alias = root.appendingPathComponent("tech.itoolbox.dev-Inbox", isDirectory: true)
        let name = "same.txt"
        let file = alias.appendingPathComponent(name)
        let first = root.appending(path: "one")
        let second = root.appending(path: "two")
        for target in [first, second] {
            try manager.createDirectory(at: target, withIntermediateDirectories: false)
            try Data(target.lastPathComponent.utf8).write(to: target.appendingPathComponent(name))
        }
        try manager.createSymbolicLink(at: alias, withDestinationURL: first)
        let notes = try XCTUnwrap(ImportItem.documents([file], format: .documents).first)
        let drive = try XCTUnwrap(ImportItem.documents([file], format: .drive).first)
        try manager.removeItem(at: alias)
        try manager.createSymbolicLink(at: alias, withDestinationURL: second)
        let copy = try await notes.copy(into: root)
        XCTAssertEqual(try DocumentMarkdown.convert(copy.url, title: ""), "one")
        let selected = try await DriveFile.selected(drive)
        XCTAssertEqual(selected.name, name)
        XCTAssertEqual(try Data(contentsOf: selected.url), Data("one".utf8))
        XCTAssertEqual(try Data(contentsOf: file), Data("two".utf8))
    }

    func testAnonymousAndStemOnlyPDFPastesProduceOpenableDriveCopies() async throws {
        let bytes = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 96, height: 72)).pdfData { page in
            page.beginPage()
            page.cgContext.fill(CGRect(x: 4, y: 4, width: 20, height: 12))
        }
        for suggested in [nil, "Invoice", "Invoice.PDF"] as [String?] {
            let provider = NSItemProvider()
            provider.suggestedName = suggested
            provider.registerDataRepresentation(forTypeIdentifier: UTType.pdf.identifier, visibility: .all) { send in
                send(bytes, nil)
                return nil
            }
            let file = try await DriveFile.selected(.pasted(provider, format: .drive))
            let expected = suggested == nil ? "可共享文件.pdf" : (suggested == "Invoice" ? "Invoice.pdf" : "Invoice.PDF")
            XCTAssertEqual(file.name, expected)
            XCTAssertEqual(try Data(contentsOf: file.url), bytes)
            try DocumentDisk.verify(file.url, pages: 1)
        }
    }
}
#endif
