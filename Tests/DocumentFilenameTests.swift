import Foundation
import XCTest
@testable import ToolboxCore

final class DocumentFilenameTests: XCTestCase {
    func testSourceLabelNeverShowsAnInternalFilenameOrFolder() {
        let token = UUID().uuidString
        let candidates: [String?] = [nil, "", "../原件.png", "C:\\文件\\图.jpg", "秘密\n路径", "file:///tmp/a",
                                     ".hidden", "IMG\u{202E}gpj", token + ".jpg",
                                     "tmp-" + token.replacingOccurrences(of: "-", with: ""),
                                     String(repeating: "图", count: 350)]
        for name in candidates { XCTAssertNil(DocumentFilename.sourceLabel(name)) }
        XCTAssertEqual(DocumentFilename.sourceLabel("  分组👩‍💻 12.jpg "), "分组👩‍💻 12.jpg")
    }

    func testEmojiJoinersAreConfinedToOneGrapheme() throws {
        for stem in ["账单", "Report.2026", "e\u{301}", "👍🏽", "👩🏽‍💻报告", "家庭👨‍👩‍👧‍👦", "🏳️‍🌈", "👩🏻‍⚕️", "❤️‍🔥"] {
            let name = stem + ".PDF"
            XCTAssertEqual(try DocumentFilename.component(name), name)
            XCTAssertEqual(DocumentFilename.pdfStem(name), stem)
            let result = try DocumentFilename.available(stem, "docx") { _ in false }
            XCTAssertEqual(Array(result.utf8), Array((stem + ".docx").utf8))
        }
        for invalid in ["\u{200D}", "a\u{200D}b", "👩\u{200D}", "\u{200D}💻", "👩\u{200D}\u{200D}💻",
                        "👩\u{200D}x", "1\u{200D}2", "👩‍💻\u{200B}", "👩‍💻\u{200C}", "\u{202E}fdp"] {
            XCTAssertThrowsError(try DocumentFilename.component(invalid))
            XCTAssertNil(DocumentFilename.pdfStem(invalid + ".pdf"))
        }
    }

    func testInvalidPathsAndDiscardedTailsNeverReachDestinationLookup() {
        let long = String(repeating: "图", count: 90)
        for name in ["", "  ", ".", "..", " .hidden", "ab/../cd", "/tmp/a", "C:\\tmp", "a:b", "a\0b",
                     long + "/x", long + "👩‍💻\\x", long + "\n", long + "\u{2028}", long + "\u{2066}"] {
            XCTAssertThrowsError(try DocumentFilename.available(name, "docx", generated: true) { _ in
                XCTFail("Looked up an invalid path")
                return false
            })
        }
        for invalid in ["..", "a/b", "a:b", "a\\b", "b\n", " x", "\u{200D}"] {
            XCTAssertThrowsError(try DocumentFilename.available("file", invalid) { _ in false })
            XCTAssertThrowsError(try DocumentFilename.available("file", "jpg", suffix: invalid) { _ in false })
        }
        for label in ["", "  ", ".pdf", ".hidden.pdf", "../report.pdf", "a\\report.pdf", "a.pdf.txt", "a.pdf\n"] {
            XCTAssertNil(DocumentFilename.pdfStem(label))
        }
    }

    func testByteLimitReservesExtensionPageAndCollisionNumber() throws {
        let prefix = String(repeating: "表", count: 66)
        let family = "👨‍👩‍👧‍👦"
        let stem = prefix + family + " (2)"
        XCTAssertThrowsError(try DocumentFilename.available(stem, "docx") { _ in false })
        let original = try DocumentFilename.available(stem, "pdf", generated: true) { _ in false }
        XCTAssertEqual(original, prefix + " (2).pdf")
        let word = try DocumentFilename.available(try XCTUnwrap(DocumentFilename.pdfStem(original)), "docx",
                                                   generated: true) { _ in false }
        XCTAssertEqual(word, prefix + " (2).docx")
        var used = Set<String>()
        for i in 1...12 {
            let next = try DocumentFilename.available(String(repeating: "A", count: 230), "jpg",
                                                       suffix: "-001", generated: true) { used.contains($0) }
            let ordinal = i == 1 ? "" : " (\(i))"
            XCTAssertTrue(next.hasSuffix("-001" + ordinal + ".jpg"))
            XCTAssertEqual(next.utf8.count, 219)
            XCTAssertTrue(used.insert(next).inserted)
        }
        let hugeCluster = "e" + String(repeating: "\u{301}", count: 112)
        let short = try DocumentFilename.available(hugeCluster, "docx", generated: true) { _ in false }
        XCTAssertEqual(short, "_.docx")
    }
}
