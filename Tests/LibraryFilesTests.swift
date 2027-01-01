import Foundation
import XCTest
@testable import ToolboxCore

final class LibraryFilesTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func file(_ url: URL, batch: UUID = UUID(), labels: LibraryLabels = .init()) -> LibraryFile {
        LibraryFile(id: .init(batch: batch, name: url.lastPathComponent), url: url,
                    saved: Date(timeIntervalSince1970: 1_700_000_000), operation: "表格提取", labels: labels)
    }

    func testChineseSearchReturnsOnlyMatchingSiblingAndSupportsDocxTables() throws {
        let root = try folder(), batch = UUID()
        let a = root.appendingPathComponent("第一份.txt")
        let b = root.appendingPathComponent("第二份.txt")
        let c = root.appendingPathComponent("明细.docx")
        try Data("普通文件".utf8).write(to: a)
        try Data("开票 报 销\n明细 ＡＢＣ金额 17.25".utf8).write(to: b)
        let table = ExtractedTable(page: 1, number: 1, estimated: false, rows: [["报销明细", "17.25"]], merged: [])
        try WordDocument.writeTables([table], to: c)
        let files = [a, b, c].map { file($0, batch: batch) }
        let result = try LibrarySearch.search(files, query: "报销明细", scope: .all)
        XCTAssertEqual(result.hits.map(\.id), [files[1].id, files[2].id])
        XCTAssertEqual(result.unreadable, 0)
        for hit in result.hits {
            guard case .body(let excerpt, nil) = hit.match else { return XCTFail("正文缺失") }
            XCTAssertTrue(excerpt.contains("报销明细"))
        }
        XCTAssertEqual(try LibrarySearch.search(files, query: "abc", scope: .contents).hits.map(\.id), [files[1].id])
        XCTAssertTrue(try LibrarySearch.search(files, query: "报销", scope: .details).hits.isEmpty)
        XCTAssertTrue(try LibrarySearch.search(files, query: "第一份", scope: .contents).hits.isEmpty)
        XCTAssertEqual(try LibrarySearch.search(files, query: "表格提取", scope: .details).hits.count, 3)
        XCTAssertEqual(try LibrarySearch.search(files, query: "2023-11", scope: .details).hits.count, 3)
    }

    func testUnreadableFilesAndUnsupportedContentKeepNameAndTagSearch() throws {
        let root = try folder()
        let a = file(root.appendingPathComponent("损坏.docx"))
        let b = file(root.appendingPathComponent("图片.png"), labels: .init(tags: ["客户ABC"]))
        let c = file(root.appendingPathComponent("中文.txt"))
        try Data([0, 2, 3]).write(to: a.url)
        try Data("不应搜索".utf8).write(to: b.url)
        try Data([0xd6, 0xd0, 0xce, 0xc4]).write(to: c.url) // GBK
        let result = try LibrarySearch.search([a, b, c], query: "中文", scope: .contents)
        XCTAssertEqual(result.unreadable, 1)
        XCTAssertEqual(result.unsupported, 1)
        XCTAssertEqual(result.hits.map(\.id), [c.id])
        XCTAssertEqual(try LibrarySearch.search([a, b], query: "客户abc", scope: .all).hits.first?.match, .tag)
        XCTAssertEqual(try LibrarySearch.search([a, b], query: "损坏", scope: .all).hits.first?.match, .name)
    }

    func testIndependentLabelsRecentsAndBoundedHistory() throws {
        let root = try folder()
        let url = root.appendingPathComponent("同名.txt")
        let labels = LibraryLabels(favorite: true, tags: LibraryLabels.unique([" 合同 ", "合同", "AbC", "ａｂＣ"]),
                                   lastOpened: Date(timeIntervalSince1970: 10))
        XCTAssertEqual(labels.tags, ["合同", "AbC"])
        XCTAssertTrue(LibraryLabels.valid(labels.tags))
        XCTAssertFalse(LibraryLabels.valid([String(repeating: "文", count: 33)]))
        XCTAssertEqual(try JSONDecoder().decode(LibraryLabels.self, from: JSONEncoder().encode(labels)), labels)
        let a = file(url, labels: labels)
        let b = file(url, labels: .init(lastOpened: Date(timeIntervalSince1970: 20)))
        let files = [a, b, file(root.appendingPathComponent("其他.txt"))]
        XCTAssertNotEqual(a.id, b.id)
        XCTAssertEqual(LibraryFile.filtered(files, by: .recent, tag: nil).map(\.id), [b.id, a.id])
        XCTAssertEqual(LibraryFile.filtered(files, by: .favorites, tag: nil).map(\.id), [a.id])
        XCTAssertEqual(LibraryFile.filtered(files, by: .all, tag: "ABC").map(\.id), [a.id])
        var history = LibrarySearchHistory()
        for i in 0..<20 { history.submit("凭证\(i)") }
        history.submit("  凭证15 ")
        history.submit("  ")
        XCTAssertEqual(history.terms.count, LibrarySearchHistory.limit)
        XCTAssertEqual(history.terms.prefix(2), ["凭证15", "凭证19"])
        history.remove("凭证15")
        XCTAssertFalse(history.terms.contains("凭证15"))
        for name in [".record", "..", "../other", "/other", "sub/file"] { XCTAssertFalse(LibraryFile.validName(name)) }
    }

    func testExactGroupsAcrossNamesAndBatchesWithSameSizeDifferentTail() throws {
        let root = try folder(), batch = UUID()
        let data = Data(repeating: 0x38, count: 2 * 256 * 1024 + 17)
        var changed = data
        changed[changed.count - 1] = 0
        let names = ["a.txt", "b.bin", "c.txt", "d.bin", "e.csv", "f.tmp"]
        let files = names.enumerated().map { i, name in
            file(root.appendingPathComponent(name), batch: i < 2 ? batch : UUID())
        }
        for (i, contents) in [data, data, changed, data, Data([2]), Data([2])].enumerated() {
            try contents.write(to: files[i].url)
        }
        let missing = file(root.appendingPathComponent("missing"))
        let link = file(root.appendingPathComponent("link"))
        try FileManager.default.createSymbolicLink(at: link.url, withDestinationURL: files[0].url)
        let result = try LibraryDuplicates.scan(files + [files[0], missing, link])
        XCTAssertEqual(result.skipped, [link.id, missing.id])
        XCTAssertEqual(result.groups.map { $0.files.map(\.id.name) }, [["a.txt", "b.bin", "d.bin"], ["e.csv", "f.tmp"]])
        XCTAssertEqual(result.groups.first?.bytes, UInt64(data.count))
        XCTAssertEqual(try Data(contentsOf: files[2].url), changed)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 7)
    }

    func testOnDemandSearchIsBoundedAndReadsCurrentBytes() throws {
        let root = try folder()
        let item = file(root.appendingPathComponent("资料.txt"))
        let text = String(repeating: "开头", count: 150) + "明细凭证" + String(repeating: "结尾", count: 150)
        try Data(text.utf8).write(to: item.url)
        let progress = Progress(totalUnitCount: 1)
        let result = try LibrarySearch.search([item], query: "明细凭证", scope: .contents, progress: progress)
        let hit = try XCTUnwrap(result.hits.first)
        guard case .body(let excerpt, nil) = hit.match else { return XCTFail("Expected excerpt") }
        XCTAssertTrue(excerpt.contains("明细凭证"))
        XCTAssertLessThanOrEqual(excerpt.count, 90)
        XCTAssertEqual(progress.completedUnitCount, 1)
        try Data("项目甲 123 456".utf8).write(to: item.url)
        for term in ["明细凭证", "项目甲123456", "123456"] {
            XCTAssertTrue(try LibrarySearch.search([item], query: term, scope: .contents).hits.isEmpty)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["资料.txt"])
        try Data(repeating: 65, count: DocumentMarkdown.outputLimit + 1).write(to: item.url)
        XCTAssertEqual(try LibrarySearch.search([item], query: "A", scope: .contents).unreadable, 1)
    }

    func testChineseRadicalsInExtractedTextAreSearchableWithoutRewritingTheSource() throws {
        let root = try folder()
        let item = file(root.appendingPathComponent("资料.txt"))
        // U+2EDA is observed in PDFKit's export of the 105-page fixture.
        let original = "第 52 ⻚ / PAGE-52\n⾦\n额 17.25\n签署⽇期\n⻋牌 ⻔牌 123 456"
        try Data(original.utf8).write(to: item.url)
        for term in ["第 52 页", "金额 17.25", "签署日期", "车牌", "门牌", "⻚"] {
            let report = try LibrarySearch.search([item], query: term, scope: .contents)
            XCTAssertEqual(report.hits.map(\.id), [item.id], term)
        }
        for term in ["第 52 頁", "金额 1725", "门牌 123456", "车身"] {
            XCTAssertTrue(try LibrarySearch.search([item], query: term, scope: .contents).hits.isEmpty, term)
        }
        XCTAssertEqual(try Data(contentsOf: item.url), Data(original.utf8))
        let match = try LibrarySearch.search([item], query: "第 52 页", scope: .contents).hits.first?.match
        guard case .body(let excerpt, nil) = match else { return XCTFail("No text excerpt") }
        XCTAssertTrue(excerpt.contains("第 52 ⻚"))
        try Data("第 52 页".utf8).write(to: item.url)
        XCTAssertEqual(try DocumentMarkdown.convert(item.url, title: ""), "第 52 页")
        let report = try LibrarySearch.search([item], query: "⻚", scope: .contents)
        XCTAssertEqual(report.unreadable, 0)
        XCTAssertEqual(report.hits.count, 1)
        XCTAssertEqual(try String(contentsOf: item.url, encoding: .utf8), "第 52 页")
    }

    func testSameURLCanAlternateBetweenShortTextLongTextAndRejectedLinks() throws {
        let root = try folder()
        var url = root.appendingPathComponent("资料.txt")
        let source = root.appendingPathComponent("原件.txt")
        try Data("只在原件中".utf8).write(to: source)
        try Data().write(to: url)
        _ = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        url.setTemporaryResourceValue(NSNumber(value: 0), forKey: .fileSizeKey)
        let item = file(url)
        for text in ["页", "第 52 页已核对，附英文摘要。", "页"] {
            try Data(text.utf8).write(to: url, options: .atomic)
            let found = try LibrarySearch.search([item], query: "⻚", scope: .contents)
            XCTAssertEqual(found.unreadable, 0)
            XCTAssertEqual(found.hits.map(\.match), [.body(excerpt: text, page: nil)])
            XCTAssertEqual(try DocumentMarkdown.convert(item.url, title: ""), text)
        }
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: source)
        let blocked = try LibrarySearch.search([item], query: "原件", scope: .contents)
        XCTAssertEqual(blocked.unreadable, 1)
        XCTAssertTrue(blocked.hits.isEmpty)
        XCTAssertThrowsError(try DocumentMarkdown.convert(item.url, title: ""))
        try FileManager.default.removeItem(at: url)
        try Data("重新可读".utf8).write(to: url)
        let again = try LibrarySearch.search([item], query: "重新可读", scope: .contents)
        XCTAssertEqual(again.hits.map(\.id), [item.id])
        XCTAssertEqual(try Data(contentsOf: source), Data("只在原件中".utf8))
    }

    func testSearchRejectsSymlinksAndHistoryRejectsInvalidTerms() throws {
        let root = try folder()
        let file = file(root.appendingPathComponent("链接.txt"))
        let target = root.appendingPathComponent("合成.txt")
        try Data("不可见".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: file.url, withDestinationURL: target)
        let result = try LibrarySearch.search([file], query: "不可见", scope: .contents)
        XCTAssertTrue(result.hits.isEmpty)
        XCTAssertEqual(result.unreadable, 1)
        var history = LibrarySearchHistory()
        history.submit("换\n行")
        history.submit(String(repeating: "合", count: 513))
        XCTAssertTrue(history.terms.isEmpty)
        history.submit("abc")
        history.submit(" ＡｂＣ ")
        XCTAssertEqual(history.terms, ["ＡｂＣ"])
    }

    func testCancelledOperationsPublishNoPartialReport() throws {
        let progress = Progress(totalUnitCount: 1)
        progress.cancel()
        let sample = file(try folder().appendingPathComponent("尚未读取.txt"))
        XCTAssertThrowsError(try LibraryDuplicates.scan([sample], progress: progress)) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertThrowsError(try LibrarySearch.search([sample], query: "查询", scope: .all, progress: progress)) {
            XCTAssertTrue($0 is CancellationError)
        }
    }
}
