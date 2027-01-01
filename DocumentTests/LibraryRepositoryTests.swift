#if canImport(iToolbox) && os(iOS)
import PDFKit
import UIKit
import XCTest
@testable import iToolbox

final class LibraryRepositoryTests: XCTestCase {
    private func folder() throws -> URL {
        let url = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(url) }
        return url
    }

    func testLegacyBatchKeepsIndependentLabelsWhenRemovingOneSibling() async throws {
        struct Legacy: Encodable {
            let id = UUID()
            let date = Date()
            let operation = "store"
            let names = ["一.txt", "二.txt"]
        }
        let old = Legacy()
        let root = try folder()
        let batch = try DocumentDisk.directory(root.appending(path: old.id.uuidString))
        let manifest = batch.appending(path: ".record")
        try JSONEncoder().encode(old).write(to: manifest)
        for name in old.names {
            try Data("只保留在文件中的测试正文".utf8).write(to: batch.appendingPathComponent(name))
        }
        let store = Repository(root: root)
        let original = try await store.records()
        let files = try XCTUnwrap(original.first).entries
        XCTAssertEqual(files.map(\.id.name), old.names)
        guard files.count == 2 else { return }
        try await store.update(files[1].id, .toggleFavorite)
        try await store.update(files[1].id, .tags([" 合同 ", "合同", "报销"]))
        try await store.update(files[1].id, .opened(Date(timeIntervalSince1970: 120)))
        try await store.update(files[0].id, .opened(Date(timeIntervalSince1970: 60)))
        let reopened = Repository(root: root)
        let stored = try await reopened.records()
        let entries = try XCTUnwrap(stored.first).entries
        XCTAssertEqual(LibraryFile.filtered(entries, by: .favorites, tag: "合同").map(\.id), [files[1].id])
        XCTAssertEqual(LibraryFile.filtered(entries, by: .recent, tag: nil).map(\.id), [files[1].id, files[0].id])
        try await reopened.clearRecent()
        try await reopened.remove(files[0].id)
        do {
            try await store.update(files[0].id, .toggleFavorite)
            XCTFail("A stale row must not restore a removed sibling")
        } catch { XCTAssertTrue(error is DocumentIssue) }
        let updated = try await store.records()
        let remaining = try XCTUnwrap(updated.first)
        XCTAssertEqual(remaining.names, [old.names[1]])
        XCTAssertEqual(remaining.entries.first?.labels, LibraryLabels(favorite: true, tags: ["合同", "报销"]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: files[0].url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: files[1].url.path))
        let encoded = String(decoding: try Data(contentsOf: manifest), as: UTF8.self)
        XCTAssertFalse(encoded.contains("测试正文"))
        XCTAssertFalse(encoded.contains(root.lastPathComponent))
    }

    func testPublishNumberingIsOnlyForNamedMultiFileBatches() async throws {
        let root = try folder()
        let store = Repository(root: root.appending(path: "library"))
        let source = root.appending(path: "原名.txt")
        try Data("编号".utf8).write(to: source)
        let pair = [source, source]
        let first = try await store.publish(pair, name: "资料", operation: "rename", start: 37)
        XCTAssertEqual(first.names, ["资料-037.txt", "资料-038.txt"])
        let standard = try await store.publish(pair, name: "资料", operation: "rename")
        XCTAssertEqual(standard.names, ["资料-001.txt", "资料-002.txt"])
        let single = try await store.publish([source], name: "资料", operation: "rename", start: 999_999)
        XCTAssertEqual(single.names, ["资料.txt"])
        let unnamed = try await store.publish(pair, name: nil, operation: "store", start: 22)
        XCTAssertEqual(unnamed.names, ["原名.txt", "原名 (2).txt"])
        for invalid in [0, -1, 1_000_000] {
            do {
                _ = try await store.publish(pair, name: "资料", operation: "rename", start: invalid)
                XCTFail("Invalid starting number was accepted")
            } catch { XCTAssertTrue(error is DocumentIssue) }
        }
        let records = try await store.records()
        XCTAssertEqual(records.count, 4)
    }

    func testFlattenedEquivalentNamesKeepDistinctContentsLabelsAndHistoryAfterRemoval() async throws {
        let job = try folder()
        let root = job.appending(path: "library")
        let store = Repository(root: root)
        let prefix = String(repeating: "档", count: 68)
        let first = prefix + "caf\u{e9}"
        let second = prefix + "cafe\u{301}"
        let upper = prefix + "CAFÉ"
        let names = [first + ".txt", first + " (2).txt", second + ".txt", upper + ".txt"]
        let inputs = try names.enumerated().map { index, name in
            let parent = try DocumentDisk.directory(job.appending(path: "source-\(index)"))
            let file = parent.appendingPathComponent(name)
            try Data("body-\(index)".utf8).write(to: file, options: .withoutOverwriting)
            return file
        }
        let record = try await store.publish(inputs, name: nil, operation: "unzip")
        XCTAssertEqual(record.names, [names[0], names[1], second + " (3).txt", upper + " (4).txt"])
        XCTAssertTrue(record.names.allSatisfy { $0.utf8.count <= DocumentFilename.limit })
        XCTAssertEqual(Set(record.entries.map(\.id)).count, inputs.count)
        for (index, entry) in record.entries.enumerated() {
            try await store.update(entry.id, .tags(["tag-\(index)"]))
            try await store.update(entry.id, .opened(Date(timeIntervalSince1970: Double(index + 1))))
        }
        let reopened = Repository(root: root)
        let inventory = try await reopened.inventory()
        XCTAssertEqual(inventory.unreadable, 0)
        XCTAssertEqual(inventory.records.map(\.names), [record.names])
        try await reopened.remove(try XCTUnwrap(record.entries.first).id)
        let records = try await store.records()
        let remaining = try XCTUnwrap(records.first)
        XCTAssertEqual(remaining.names, Array(record.names.dropFirst()))
        for (offset, entry) in remaining.entries.enumerated() {
            let index = offset + 1
            XCTAssertEqual(entry.labels.tags, ["tag-\(index)"])
            XCTAssertEqual(entry.labels.lastOpened, Date(timeIntervalSince1970: Double(index + 1)))
            XCTAssertEqual(try Data(contentsOf: entry.url), Data("body-\(index)".utf8))
        }
        for (index, input) in inputs.enumerated() {
            XCTAssertEqual(try Data(contentsOf: input), Data("body-\(index)".utf8))
        }
    }

    func testSearchDoesNotWriteTextAndHistoryCanBeClearedIndependently() async throws {
        let root = try folder()
        let folder = root.appending(path: "copies")
        let store = Repository(root: folder)
        let source = root.appending(path: "票据.txt")
        try Data("待报销的合成票据".utf8).write(to: source)
        let batch = try await store.publish([source], name: nil, operation: "store")
        let result = try LibrarySearch.search(batch.entries, query: "报销", scope: .contents)
        XCTAssertEqual(result.hits.count, 1)
        let history = try await store.history()
        XCTAssertTrue(history.terms.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [batch.id.uuidString])
        try await store.changeHistory(.submit("票据"))
        try await store.changeHistory(.submit("年报"))
        try await store.changeHistory(.remove("年报"))
        let saved = try await Repository(root: folder).history()
        XCTAssertEqual(saved.terms, ["票据"])
        try await store.changeHistory(.clear)
        let cleared = try await store.history()
        XCTAssertTrue(cleared.terms.isEmpty)
        XCTAssertEqual(try Data(contentsOf: batch.files[0]), try Data(contentsOf: source))
    }

    @MainActor
    func testPDFSkipsCoveredAndCroppedPagesButFindsVisibleChineseOnLaterPage() throws {
        let url = try folder().appending(path: "页面.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 480, height: 320)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for text in ["ANNOTATED", "CROPPED", "中文发票报销"] {
                context.beginPage()
                (text as NSString).draw(at: CGPoint(x: 20, y: 50), withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
            }
        }
        let document = try XCTUnwrap(PDFDocument(data: data))
        let overlay = PDFAnnotation(bounds: bounds, forType: .square, withProperties: nil)
        overlay.interiorColor = .black
        try XCTUnwrap(document.page(at: 0)).addAnnotation(overlay)
        try XCTUnwrap(document.page(at: 1)).setBounds(CGRect(x: 300, y: 0, width: 160, height: 320), for: .cropBox)
        XCTAssertTrue(document.write(to: url))
        let file = LibraryFile(id: .init(batch: UUID(), name: url.lastPathComponent), url: url,
                               saved: Date(), operation: "store", labels: .init())
        for query in ["ANNOTATED", "CROPPED"] {
            let result = try LibrarySearch.search([file], query: query, scope: .contents)
            XCTAssertTrue(result.hits.isEmpty)
            XCTAssertEqual(result.skippedPages, 2)
            XCTAssertEqual(result.unreadable, 0)
        }
        let result = try LibrarySearch.search([file], query: "发票报销", scope: .contents)
        XCTAssertEqual(result.skippedPages, 2)
        let hit = try XCTUnwrap(result.hits.first)
        guard case .body(let text, let page) = hit.match else { return XCTFail("Missing body match") }
        XCTAssertEqual(page, 3)
        XCTAssertTrue(text.contains("发票报销"))
        XCTAssertFalse(text.contains("ANNOTATED"))
        XCTAssertFalse(text.contains("CROPPED"))
    }

    func testContextMenuUsesPickerRules() {
        for name in ["file.PDF", "a.jpg", "a.docx", "a.zip", ".record", "plain"] {
            let url = URL(fileURLWithPath: "/tmp/" + name)
            for tool in DocumentTool.allCases {
                XCTAssertEqual(tool.accepts(url), tool.importFormat.accepts(url), "\(tool.rawValue) \(name)")
            }
        }
    }
}
#endif
