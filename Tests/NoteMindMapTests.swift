import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import XCTest
@testable import ToolboxCore

final class NoteMindMapTests: XCTestCase {
    private final class TreeReader: NSObject, XMLParserDelegate {
        var titles = [String]()
        var parents = [Int?]()
        var stack = [Int]()
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes: [String: String]) {
            guard name == "outline" else { return }
            parents.append(stack.last)
            stack.append(titles.count)
            titles.append(attributes["text"] ?? "")
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            if name == "outline" { _ = stack.popLast() }
        }
    }

    func testHierarchyWithHeadingsListsAndEdits() async throws {
        let text = "# 项目\n## 镜片\n- 非球面\n    1. 检查 A\n    2. 检查 B\n- 球面\n## 工艺\n面形。公差！"
        var map = try await NoteMindMap.make(text, title: "笔记")
        XCTAssertEqual(map.nodes.map(\.title), ["项目", "镜片", "非球面", "1. 检查 A", "2. 检查 B", "球面", "工艺", "面形。", "公差！"])
        XCTAssertEqual(map.nodes.map(\.children), [[1, 6], [2, 5], [3, 4], [], [], [], [7, 8], [], []])
        try map.rename(2, to: "  非球面镜片  ")
        XCTAssertEqual(map.nodes[2].title, "非球面镜片")
        XCTAssertThrowsError(try map.rename(2, to: "  \n"))
        XCTAssertThrowsError(try map.rename(-1, to: "x"))
        XCTAssertEqual(map.nodes[2].children, [3, 4])
        XCTAssertTrue(text.contains("- 非球面\n"))
        let plain = try await NoteMindMap.make("输入这一行。第二句有 3.50 mm。", title: "文字笔记")
        XCTAssertEqual(plain.nodes.map(\.title), ["文字笔记", "输入这一行。", "第二句有 3.50 mm。"])
    }

    func testSummaryDividerAndCodeBlockStaySeparate() async throws {
        let text = "## 原文要点\n- 提取一句\n---\n# 正文\n```\n# literal\n**unformatted**\n```\n\\- 20"
        let map = try await NoteMindMap.make(text, title: "记录")
        XCTAssertEqual(map.nodes.map(\.title), ["记录", "原文要点", "提取一句", "正文", "# literal", "**unformatted**", "- 20"])
        XCTAssertEqual(map.nodes[0].children, [1, 3])
        XCTAssertEqual(map.nodes[3].children, [4, 5, 6])
    }

    func testLocalAndLinkedTimelinesKeepCueTimesAndText() async throws {
        let cues = [NoteCue(start: 2, text: "在海边。"), NoteCue(start: 66, text: "抵达 *灯塔*。")]
        for source in [nil, URL(string: "https://youtu.be/abcdefghijk?track=secret")] {
            let text = try TimelineNotes.markdown(cues, title: "散步", source: source)
            let map = try await NoteMindMap.make(text, title: "视频")
            XCTAssertEqual(Array(map.nodes.suffix(5).map(\.title)), ["时间轴", "00:00", "00:02 在海边。", "01:00", "01:06 抵达 *灯塔*。"])
            XCTAssertFalse(try map.opml().contains("track=secret"))
        }
    }

    func testFoldAndPaginationPreserveGeometryAndCompleteOPML() async throws {
        let children = (1...12).map { "- 目标 \($0)" }.joined(separator: "\n")
        let map = try await NoteMindMap.make("## 项目\n" + children, title: "计划")
        let first = map.diagram(page: -999, folded: [])
        XCTAssertEqual(first.page, 0)
        XCTAssertEqual(first.pageCount, 3)
        XCTAssertEqual(first.rows, 5)
        XCTAssertEqual(first.columns, 3)
        XCTAssertEqual(first.blocks.map(\.row), [2, 2, 0, 1, 2, 3, 4])
        let last = map.diagram(page: 999, folded: [])
        XCTAssertEqual(last.blocks.map(\.id), [0, 1, 12, 13])
        XCTAssertEqual(last.blocks.map(\.row), [0.5, 0.5, 0, 1])
        let closed = map.diagram(page: 1, folded: [1])
        XCTAssertEqual(closed.blocks.map(\.id), [0, 1])
        XCTAssertEqual(closed.pageCount, 1)
        let xml = try map.opml()
        for node in map.nodes { XCTAssertTrue(xml.contains("text=\"\(node.title)\"")) }
    }

    func testOPMLRoundTripAndSafeOutput() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        var map = try await NoteMindMap.make("# 星图\n## 地球\n- 卫星\n- X", title: "未命名")
        try map.rename(0, to: "../🪐⭐/A:\nB")
        try map.rename(2, to: "<x \"&amp;\" />\t地球's \u{1}月亮")
        let file = try await map.export(into: folder)
        XCTAssertEqual(file.pathExtension, "opml")
        XCTAssertEqual(file.deletingLastPathComponent().standardizedFileURL.path, folder.standardizedFileURL.path)
        let data = try Data(contentsOf: file)
        let reader = TreeReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        XCTAssertTrue(parser.parse(), parser.parserError?.localizedDescription ?? "")
        XCTAssertEqual(reader.titles, ["../🪐⭐/A:\nB", "地球", "<x \"&amp;\" />\t地球's �月亮", "X"])
        XCTAssertEqual(reader.parents, [nil, 0, 1, 1])
        do {
            _ = try await map.export(into: folder)
            XCTFail("不得覆盖已导出的文件")
        } catch { XCTAssertTrue(error is DocumentMarkdown.Failure) }
        XCTAssertEqual(try Data(contentsOf: file), data)
    }

    func testEmptyAndExcessiveInputsFailWithoutPartialSuccess() async throws {
        for draft in ["\r\n ---\n", String(repeating: "字", count: 22000), String(repeating: "- x\n", count: 4000),
                      (1...13).map { String(repeating: " ", count: $0) + "- x" }.joined(separator: "\n")] {
            do {
                _ = try await NoteMindMap.make(draft, title: "测试")
                XCTFail("不应返回不完整的导图")
            } catch { XCTAssertTrue(error is DocumentMarkdown.Failure) }
        }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await NoteMindMap.make("测试", title: "原文")
        }
        do { _ = try await task.value; XCTFail("不应忽略取消") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
}
