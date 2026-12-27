import Foundation
import XCTest
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
@testable import ToolboxCore

final class DriveImportTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    func testDriveRetainsPickerBytesAfterProviderRevokesPath() async throws {
        let root = try directory()
        let data = Data((0..<1024).map { UInt8(truncatingIfNeeded: $0) })
        let files = ["镜头.step", "报告.PDF.tmp", "日志.temp", "简报"]
        let picked = try files.map { name -> ImportItem in
            let url = root.appendingPathComponent(name)
            try data.write(to: url)
            let item = ImportItem.document(url, format: .drive)
            try FileManager.default.removeItem(at: url)
            try Data([0]).write(to: url)
            return item
        }
        let result = await DriveImportBatch.prepare(picked, existing: []) { _, _ in }
        XCTAssertNil(result.issue)
        XCTAssertEqual(result.files.map(\.name), files)
        for file in result.files { XCTAssertEqual(try Data(contentsOf: file.url), data) }
    }

    func testOneMissingOrOversizeFileDoesNotLoseOtherSelections() async throws {
        let root = try directory()
        let good = root.appendingPathComponent("记录.txt")
        try Data("第一份".utf8).write(to: good)
        let empty = root.appendingPathComponent("空文件")
        try Data().write(to: empty)
        let large = root.appendingPathComponent("太大.mov")
        try Data().write(to: large)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: UInt64(DriveRequest.fileLimit + 1))
        try handle.close()
        let missing = root.appendingPathComponent("已移除.pdf")
        let list = [good, missing, large, empty].map { ImportItem.picked($0, format: .drive) }
        let result = await DriveImportBatch.prepare(list, existing: []) { _, _ in }
        XCTAssertEqual(result.files.map(\.name), ["记录.txt", "空文件"])
        XCTAssertEqual(result.files.last?.size, 0)
        XCTAssertEqual(result.failures.count, 2)
        XCTAssertTrue(result.issue?.contains("已移除.pdf") == true)
        XCTAssertTrue(result.issue?.contains("太大.mov") == true)
    }

    func testTypedPastesKeepNamesAndNeverUseTheProviderTemporaryExtension() throws {
        XCTAssertEqual(try DriveFile.pastedName(nil, preferredExtension: "pdf"), "可共享文件.pdf")
        XCTAssertEqual(try DriveFile.pastedName("扫描", preferredExtension: "pdf"), "扫描.pdf")
        XCTAssertEqual(try DriveFile.pastedName("扫描.PDF", preferredExtension: "pdf"), "扫描.PDF")
        XCTAssertEqual(try DriveFile.pastedName("README", preferredExtension: nil), "README")
        XCTAssertEqual(try DriveFile.pastedName("记录.tmp", preferredExtension: nil), "记录.tmp")
        XCTAssertThrowsError(try DriveFile.pastedName("../name", preferredExtension: "txt"))
        XCTAssertThrowsError(try DriveFile.pastedName("name", preferredExtension: "/bad"))
        XCTAssertThrowsError(try DriveFile.pastedName(String(repeating: "a", count: 219), preferredExtension: "txt"))
    }

    func testTwoSelectionsWithSameDriveNameKeepIndependentBytes() async throws {
        let source = try directory().appendingPathComponent("same.bin")
        try Data([1]).write(to: source)
        let first = ImportItem.document(source, format: .drive)
        try FileManager.default.removeItem(at: source)
        try Data([2]).write(to: source)
        let second = ImportItem.document(source, format: .drive)
        try FileManager.default.removeItem(at: source)
        let batch = await DriveImportBatch.prepare([first, second], existing: []) { _, _ in }
        XCTAssertNil(batch.issue)
        XCTAssertEqual(batch.files.map(\.name), ["same.bin", "same.bin"])
        XCTAssertEqual(Set(batch.files.map(\.url)).count, 2)
        XCTAssertEqual(try batch.files.map { try Data(contentsOf: $0.url) }, [Data([1]), Data([2])])
    }

    func testRemainingCapacityIsRespectedAndDuplicateNamesStayDistinct() async throws {
        let root = try directory()
        let source = root.appendingPathComponent("选中.txt")
        try Data([1, 2, 3]).write(to: source)
        let file = try DriveFile(name: "选中.txt", size: 1)
        let first = await DriveImportBatch.prepare([.picked(source, format: .drive), .picked(source, format: .drive)],
                                                  existing: Array(repeating: file, count: 31)) { _, _ in }
        XCTAssertEqual(first.files.count, 1)
        XCTAssertNotEqual(first.files.first?.url, file.url)
        XCTAssertNotNil(first.issue)
        let full = try DriveFile(name: "占位", size: DriveRequest.fileLimit)
        let second = await DriveImportBatch.prepare([.picked(source, format: .drive)],
                                                   existing: Array(repeating: full, count: 4)) { _, _ in }
        XCTAssertTrue(second.files.isEmpty)
        XCTAssertNotNil(second.issue)
    }

    #if canImport(UniformTypeIdentifiers)
    func testPastePreservesActualDocumentNotURLRepresentation() async throws {
        let url = try directory().appendingPathComponent("原文件.pdf")
        let data = Data("file bytes".utf8)
        try data.write(to: url)
        let provider = NSItemProvider()
        provider.suggestedName = "镜头说明书.pdf"
        provider.registerDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier, visibility: .all) { put in
            put(Data("file:///not-the-file".utf8), nil)
            return nil
        }
        provider.registerFileRepresentation(forTypeIdentifier: UTType.pdf.identifier, fileOptions: [],
                                            visibility: .all) { put in
            put(url, false, nil)
            return nil
        }
        let file = try await DriveFile.selected(.pasted(provider, format: .drive))
        XCTAssertEqual(file.name, "镜头说明书.pdf")
        XCTAssertEqual(try Data(contentsOf: file.url), data)
    }
    #endif
}
