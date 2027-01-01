import Foundation
import XCTest
@testable import ToolboxCore

final class NotePrintLayoutTests: XCTestCase {
    func testBasicStylesNumbersAndParagraphs() throws {
        let text = "# 报表\r\n\r\n## Week 01\n- Total **due**\n- 17.25\n+ 00102\n> 3.5%\n> 注意\n____\n"
        let lines = try NotePrintLayout.lines(text)
        XCTAssertEqual(lines.map(\.style), [.heading(1), .blank, .heading(2), .list, .list, .list, .quote, .quote, .body])
        XCTAssertEqual(lines.map(\.text), ["报表", "", "Week 01", "• Total due", "- 17.25", "+ 00102", "> 3.5%", "注意", "____"])
    }

    func testEscapedImportedTextDoesNotBecomeHeadingOrCode() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("test.txt")
        let value = "# Tag\n**1234**\nRevenue < 100 & cost > 0\n00012.90\n```"
        try Data(value.utf8).write(to: url)
        let draft = try DocumentMarkdown.convert(url, title: "文档")
        let lines = try NotePrintLayout.lines(draft)
        XCTAssertEqual(lines.first?.text, "文档")
        XCTAssertEqual(lines.dropFirst(2).map(\.text).joined(separator: "\n"), value)
        XCTAssertTrue(lines.dropFirst(2).allSatisfy { $0.style == .body })
    }

    func testCodeAndTablesRetainVerbatimPunctuation() throws {
        let source = "```swift\n# ABC\nlet n = 1_000\n- 1\n```\n| **A** | -17.25 |\n| --- | --- |\n| 0000 | =2+2 |"
        let result = try NotePrintLayout.lines(source)
        XCTAssertEqual(result.count, 6)
        XCTAssertTrue(result.allSatisfy { $0.style == .code })
        XCTAssertEqual(result[2].text, "- 1")
        XCTAssertEqual(result.last?.text, "| 0000 | =2+2 |")
        XCTAssertEqual(try NotePrintLayout.lines(source, source: true).map(\.text).joined(separator: "\n"), source)
    }

    func testHiddenDestinationsNeverFallBackToTheOriginalLine() throws {
        let hidden = ["[](file:///local-fixture(a))", "[](https://demo:fixture@example.invalid/a)",
                      "[](https://%FF:%AA@example.invalid/a)",
                      "[](../local-fixture)", "[](https://example.invalid/a?access_token=fixture)"]
        for link in hidden {
            for prefix in ["", "# ", "- ", "> "] {
                XCTAssertThrowsError(try NotePrintLayout.lines(prefix + link)) {
                    XCTAssertTrue($0 is DocumentMarkdown.Failure)
                }
            }
            let draft = "Start\n\(link)\nEnd\n\(link)"
            let lines = try NotePrintLayout.lines(draft)
            XCTAssertEqual(lines.map(\.text), ["Start", "", "End"])
            XCTAssertEqual(lines.map(\.style), [.body, .blank, .body])
            XCTAssertEqual(try NotePrintLayout.lines(draft, source: true).map(\.text).joined(separator: "\n"), draft)
        }
        let mixed = "[本地](file:///local-fixture) [账号](https://demo:fixture@example.invalid) "
            + "[01:20](https://example.invalid/t(1)) [参考](https://example.invalid/info(2))"
        XCTAssertEqual(try NotePrintLayout.lines(mixed).first?.text, "本地 账号 01:20 参考 https://example.invalid/info(2)")
        let pasted = "参考 <https://demo:fixture@example.invalid/info> demo@example.invalid"
        XCTAssertEqual(try NotePrintLayout.lines(pasted).first?.text, "参考 <https://example.invalid/info> demo@example.invalid")
        XCTAssertEqual(try NotePrintLayout.lines(pasted, source: true).first?.text, pasted)
    }

    func testPrivateLabelsRespectBackslashParityAndKeepAdjacentText() throws {
        for pairs in 0...3 {
            let slashes = String(repeating: "\\\\", count: pairs)
            let visible = String(repeating: "\\", count: pairs)
            let draft = "前[a\(slashes)\\]b](file:///DEMO) [c\(slashes)](../LOCAL) "
                + "[d\(slashes)\\[e](https://example.invalid/?token=QUERY)后"
            XCTAssertEqual(try NotePrintLayout.lines(draft).first?.text,
                           "前a\(visible)]b c\(visible) d\(visible)[e后")
            XCTAssertEqual(try NotePrintLayout.lines(draft, source: true).first?.text, draft)
        }
        let sample = #"[a\]b](https://example.invalid/?token=DEMO) [a\](1/2)b](file:///DEMO)"#
        XCTAssertEqual(try NotePrintLayout.lines(sample).first?.text, "a]b a](1/2)b")
        let nested = #"[A\](https://example.invalid/?token=INNER)B](file:///OUTER) [C\]D](<file:///x)LOCAL>)"#
        XCTAssertEqual(try NotePrintLayout.lines(nested).first?.text, "A]()B C]D")
    }

    func testNestedAndMultilinePrivateLinksPreserveOtherLinksAndLineBreaks() throws {
        let draft = "Start [A[B]C](file:///NEST(x)) [D[E](../INNER)F](https://example.invalid/?api_key=OUTER) "
            + "[Ref](https://example.invalid/p(2))\r\n"
            + "[Top\r\n中[部]\r\nEnd](\r\n  <file:///LOCAL(x)>\r\n) next\r\n"
            + #"[A\]B](https://user:AUTH@example.invalid/a) [C](../LOCAL) Tail"#
        XCTAssertEqual(try NotePrintLayout.lines(draft).map(\.text),
                       ["Start A[B]C DEF Ref https://example.invalid/p(2)", "Top", "中[部]", "End", "", " next", "A]B C Tail"])
        XCTAssertEqual(try NotePrintLayout.lines(draft, source: true).map(\.text).joined(separator: "\n"),
                       draft.replacingOccurrences(of: "\r\n", with: "\n"))
    }

    func testPublicLinksLiteralBracketsAndSubscriptsKeepTheirSpelling() throws {
        let publicText = #"[a\]b](https://example.invalid/a) [x[y]z](https://example.invalid/b) "#
            + "[Ref](https://example.invalid/c)"
        XCTAssertEqual(try NotePrintLayout.lines(publicText).first?.text,
                       "[a]b](https://example.invalid/a) [x[y]z](https://example.invalid/b) Ref https://example.invalid/c")
        let plain = #"Price \[A\] = 1/2, [a\\]b](1/2) and ](a/b)"#
        XCTAssertEqual(try NotePrintLayout.lines(plain).first?.text, #"Price [A] = 1/2, [a\]b](1/2) and ](a/b)"#)
        let call = #"handlers[items[i]](a / b)"#
        XCTAssertEqual(try NotePrintLayout.lines(DocumentMarkdown.escape(call)).first?.text, call)
        XCTAssertEqual(try NotePrintLayout.lines("`\(call)`").first?.text, call)
        let code = #"[a\]b](file:///DEMO) [x[y]z](../LOCAL)"#
        let draft = "```swift\n\(call)\n\(code)\n```\n| \(code) | 00012 |"
        let filtered = #"[a\]b]() [x[y]z]()"#
        XCTAssertEqual(try NotePrintLayout.lines(draft).map(\.text), [call, filtered, "| \(filtered) | 00012 |"])
    }

    func testManyNestedAndUnmatchedBrackets() throws {
        let openings = String(repeating: "[", count: 4096)
        let links = openings + "Visible" + String(repeating: "](file:///DEMO)", count: 4096)
        XCTAssertEqual(try NotePrintLayout.lines(links).first?.text, "Visible")
        XCTAssertEqual(try NotePrintLayout.lines(openings + links).first?.text, openings + "Visible")
        let incomplete = String(repeating: #"[bad](file:///DEMO\) "#, count: 2048) + "Tail"
        XCTAssertEqual(try NotePrintLayout.lines(incomplete).first?.text, String(repeating: "bad ", count: 2048) + "Tail")
    }

    func testPrivateTargetBoundariesDoNotConsumeVisibleNeighbors() throws {
        let draft = #"""
        [A\]B](<file:///dir [id]/DEMO>) [C[D]](file:///a\)[id]/LOCAL) End
        [First](
          https://example.invalid/?token=QUERY
          "Title"
        ) Last
        \[Old](file:///DEMO) [One\](https://example.invalid/?token=QUERY)
        [# Tag [ID]](file:///DEMO)
        [unfinished](
        Keep 1/2
        """#
        let lines = try NotePrintLayout.lines(draft)
        XCTAssertEqual(lines.map(\.text), ["A]B C[D] End", "First", "", "", " Last", "[Old]() One\\",
                                           "# Tag [ID]", "[unfinished](", "Keep 1/2"])
        XCTAssertEqual(lines.dropFirst(6).first?.style, .body)
    }

    func testSameLineCodeAndUnmatchedOpenersKeepTheirText() throws {
        for sample in ["```Case42```", "~~~0003~~~", "````a ` b```` after", "  ```**001**```"] {
            XCTAssertEqual(try NotePrintLayout.lines(sample).first?.text, sample)
            let lines = try NotePrintLayout.lines("# Title\n\(sample)\n# Tail")
            XCTAssertEqual(lines.map(\.style), [.heading(1), .code, .heading(1)])
            XCTAssertEqual(lines.map(\.text), ["Title", sample, "Tail"])
        }
        let unmatched = "intro\n```unfinished\n**00001**"
        XCTAssertEqual(try NotePrintLayout.lines(unmatched).map(\.text).joined(separator: "\n"), unmatched)
    }

    func testFenceClosersRequireSameCharacterSufficientLengthAndNoText() throws {
        for (open, short, other) in [("````", "```", "~~~~~"), ("~~~~", "~~~", "`````")] {
            let body = ["# hidden heading", short, other, open + "suffix", "  let n = 1_000", "| **A** |"]
            let draft = (["  " + open + "swift"] + body + [open + open + " \t", "## Tail"]).joined(separator: "\r\n")
            let lines = try NotePrintLayout.lines(draft)
            XCTAssertEqual(lines.dropLast().map(\.text), body)
            XCTAssertTrue(lines.dropLast().allSatisfy { $0.style == .code })
            XCTAssertEqual(lines.last, .init(text: "Tail", style: .heading(2)))
        }
    }

    func testLiteralRowsKeepDataWithoutRestoringPrivateTargets() throws {
        let body = ["handlers[i](/abc/.test(input))", #"let path = "C:\\Test""#,
                    #"handlers[i]("https://example.invalid/abc")"#]
        let row = #"  | **A** | \| | -00001 | [x](https://demo:fixture@example.invalid/a(1)) | "#
        let draft = (["```"] + body + ["`[key](file:///local-fixture)`", "```", row, "Tail"]).joined(separator: "\n")
        let lines = try NotePrintLayout.lines(draft)
        XCTAssertEqual(lines.map(\.text), body + ["`[key]()`", #"  | **A** | \| | -00001 | [x]() | "#, "Tail"])
        XCTAssertTrue(lines.dropLast().allSatisfy { $0.style == .code })
        let paths = #"| text[](/dir/fixture) | cell[a](../fixture) | row[x](C:\dir\fixture) |"#
        XCTAssertEqual(try NotePrintLayout.lines(paths).first?.text, "| text[]() | cell[a]() | row[x]() |")
        let incomplete = "| [bad](file:///local-fixture | 00001 |"
        XCTAssertEqual(try NotePrintLayout.lines(incomplete).first?.text, "| [bad]()| 00001 |")
        let escaped = #"a [b](file:///local-fixture\) tail"#
        XCTAssertEqual(try NotePrintLayout.lines(escaped).first?.text, "a b tail")
    }

    func testEscapesRulersAndSignedNumbersSurviveFormatting() throws {
        let escaped = "# Tag\n```\n~~~\n**001**\n| 01 |\n> 81%\n& <x> \\_\nhandlers[i](a/b)\narray[2](1/2)"
        let lines = try NotePrintLayout.lines(DocumentMarkdown.escape(escaped))
        XCTAssertEqual(lines.map(\.text).joined(separator: "\n"), escaped)
        XCTAssertTrue(lines.allSatisfy { $0.style == .body })
        let plain = ["---", "***", "___", "##", "* ", "+ ００３", "-  .75", "> −2.5", "00120.00"]
        let other = ["\\---", "\\- due", "\\+ credit", "- **001.20**", "+ `003`", "> **.75**"]
        let result = try NotePrintLayout.lines((plain + other).joined(separator: "\n"))
        XCTAssertEqual(result.map(\.text), plain + ["---", "- due", "+ credit", "- 001.20", "+ 003", "> .75"])
    }

    func testProgressCancellationAndPhysicalLineLimit() {
        let progress = Progress(totalUnitCount: -1)
        progress.cancel()
        XCTAssertThrowsError(try NotePrintLayout.lines("Start", progress: progress)) {
            XCTAssertTrue($0 is CancellationError)
        }
        let fences = String(repeating: "~~~\n~~~\n", count: NotePrintLayout.maxLines / 2)
        XCTAssertThrowsError(try NotePrintLayout.lines(fences + "Tail"))
    }

    func testEmptyOversizedAndUnprintableInputIsRejected() {
        for invalid in ["", "     \n   ", "\u{0000}", String(repeating: "A", count: NotePrintLayout.maxUnits + 1),
                        String(repeating: "1\n", count: NotePrintLayout.maxLines + 1)] {
            XCTAssertThrowsError(try NotePrintLayout.lines(invalid))
        }
    }

    func testSafeNamesNoDoubleSuffixOrTraversal() {
        XCTAssertEqual(NoteExportFile.pdfFilename(" abc.txt "), "abc.pdf")
        XCTAssertEqual(NoteExportFile.pdfFilename("abc.MD"), "abc.pdf")
        XCTAssertEqual(NoteExportFile.pdfFilename("abc.PDF"), "abc.pdf")
        XCTAssertEqual(NoteExportFile.pdfFilename("../"), "笔记.pdf")
        let name = NoteExportFile.pdfFilename(String(repeating: "🍎🧭", count: 350))
        XCTAssertTrue(name.hasSuffix(".pdf"))
        XCTAssertLessThanOrEqual(name.utf8.count, 204)
    }
}
