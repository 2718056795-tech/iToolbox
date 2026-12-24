import XCTest
import Foundation
#if canImport(PDFKit)
import PDFKit
#endif
@testable import ToolboxCore

final class DownloadAndOCRTests: XCTestCase {
    func testActionsOnlyUseEntireSelection() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/test"))
        let movie = MediaLink(url: url, kind: .video, referer: nil)
        let photo = MediaLink(url: url, kind: .image, referer: nil)
        let animated = MediaLink(url: url, kind: .video, referer: nil, isAnimated: true)
        let stream = MediaLink(url: url, kind: .hls, referer: nil)
        XCTAssertEqual(DownloadAction.choices(for: [], hasTransportStream: false), [])
        XCTAssertEqual(DownloadAction.choices(for: [movie], hasTransportStream: false),
                       [.gif, .transcribe, .captions, .audio, .drive])
        XCTAssertEqual(DownloadAction.choices(for: [animated], hasTransportStream: false), [.gif, .captions, .drive])
        XCTAssertEqual(DownloadAction.choices(for: [stream], hasTransportStream: true), [.drive])
        XCTAssertEqual(DownloadAction.choices(for: [stream], hasTransportStream: false),
                       DownloadAction.choices(for: [movie], hasTransportStream: false))
        XCTAssertEqual(DownloadAction.choices(for: [movie, photo], hasTransportStream: false), [.drive])
        XCTAssertEqual(DownloadAction.choices(for: [movie, movie], hasTransportStream: false), [.drive])
        for (count, expected) in [(32, [DownloadAction.recognize, .pdf, .drive]), (50, [.recognize, .pdf]), (51, [.pdf])] {
            let choices = DownloadAction.choices(for: Array(repeating: photo, count: count), hasTransportStream: false)
            XCTAssertEqual(choices, expected)
        }
    }

    func testPartialBatchPreservesNumbersAndLiteralText() throws {
        var batch = ImageTextBatch()
        batch.record("\n  小票 _123_  \n", number: 1, grouped: true)
        batch.record("  \t\n", number: 2, grouped: true)
        batch.fail(3, "图片损坏")
        batch.record("A&B | <one>", number: 4, grouped: true)
        XCTAssertEqual(batch.completed, 2)
        XCTAssertEqual(batch.issues, ["第 2 张 · 没有识别到文字", "第 3 张 · 图片损坏"])
        XCTAssertEqual(try PlainNoteText.render(batch.text), "第 1 张\n\n小票 _123_\n\n第 4 张\n\nA&B | <one>")
        var plain = ImageTextBatch()
        plain.record("a", number: 1, grouped: false)
        plain.record("b", number: 3, grouped: false)
        XCTAssertEqual(plain.text, "a\n\nb")
    }

    func testSignedLinesRemainLiteralWhileExportingOCR() throws {
        var batch = ImageTextBatch()
        let signs = "- 退款\n+ 入账\n---\n- 30.99\n\\+ 字面加号\n\\---"
        batch.record(signs, number: 1, grouped: false)
        XCTAssertEqual(try PlainNoteText.render(batch.text), signs)
    }

    func testExcessTextDoesNotErasePriorPages() {
        var batch = ImageTextBatch()
        batch.record("first", number: 1, grouped: false)
        batch.record(String(repeating: "&", count: DocumentMarkdown.outputLimit / 5 + 1), number: 2, grouped: false)
        batch.record("last", number: 3, grouped: false)
        XCTAssertEqual(batch.text, "first\n\nlast")
        XCTAssertEqual(batch.completed, 2)
        XCTAssertEqual(batch.issues.count, 1)
    }

    #if canImport(PDFKit)
    func testRealImageToEditableText() async throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Docs/ImportCheck.zip")
        let pdf = try OfficeText.archiveMember(Data(contentsOf: source), name: "02-Scan.pdf")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("sample.png")
        let doc = try XCTUnwrap(PDFDocument(data: pdf))
        let page = try XCTUnwrap(doc.page(at: 0)?.pageRef)
        let image = try XCTUnwrap(PDFRaster.png.render(page))
        XCTAssertTrue(PDFRaster.writePNG(image, to: file))
        let result = try await ImageTextBatch.recognize(file)
        XCTAssertTrue(result.uppercased().contains("GARDEN"))
        var batch = ImageTextBatch()
        batch.record(result, number: 1, grouped: false)
        let out = try await MarkdownExport.write(batch.text, title: "图片文字", into: folder, format: .plainText)
        XCTAssertTrue(try String(contentsOf: out, encoding: .utf8).uppercased().contains("GARDEN"))
    }
    #endif
}
