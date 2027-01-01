import Foundation
import PDFKit
import XCTest

@testable import iToolbox

final class NotePDFExportTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws { root = try DocumentDisk.job() }
    override func tearDownWithError() throws { if let root { DocumentDisk.clean(root) } }

    func testA4ContainsFirstAndLastLinesAndNoExternalAnnotations() async throws {
        let draft = "# Bench\n\n" + (1...185).map { "Entry\($0)End · 检查 🧭 0000120003" }.joined(separator: "\n")
            + "\n[Reference](https://example.invalid/notes)\nEndOfReport\n\n"
        let progress = Progress(totalUnitCount: -1)
        let output = try await NotePDFExport.write(draft, title: "日志.MD", source: false, in: root, progress: progress)
        XCTAssertEqual(output.lastPathComponent, "日志.pdf")
        XCTAssertEqual(progress.completedUnitCount, progress.totalUnitCount)
        let pdf = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertGreaterThan(pdf.pageCount, 1)
        XCTAssertTrue(try XCTUnwrap(pdf.page(at: 0)?.string).contains("Bench"))
        XCTAssertTrue(try XCTUnwrap(pdf.page(at: pdf.pageCount - 1)?.string).contains("EndOfReport"))
        let text = try XCTUnwrap(pdf.string)
        XCTAssertTrue(text.contains("0000120003"))
        for number in 1...185 {
            XCTAssertEqual(text.components(separatedBy: "Entry\(number)End").count, 2, "Row \(number)")
        }
        let rows = pdf.findString("Entry", withOptions: [])
        XCTAssertEqual(rows.count, 185)
        for match in rows {
            let page = try XCTUnwrap(match.pages.first)
            let bounds = match.bounds(for: page)
            XCTAssertFalse(bounds.isEmpty)
            XCTAssertTrue(page.bounds(for: .mediaBox).insetBy(dx: 42, dy: 48).contains(bounds))
        }
        for index in 0..<pdf.pageCount {
            let page = try XCTUnwrap(pdf.page(at: index))
            XCTAssertEqual(page.bounds(for: .mediaBox).width, 595.28, accuracy: 0.1)
            XCTAssertEqual(page.bounds(for: .mediaBox).height, 841.89, accuracy: 0.1)
            XCTAssertTrue(page.annotations.isEmpty)
        }
    }

    func testFormattedPagesHideTargetsButKeepCodeTableAndFollowingHeading() async throws {
        let draft = """
        # Start
        [](file:///LOCALFIXTURE)
        [](https://demo:AUTHFIXTURE@example.invalid/a)
        [Label](file:///LOCALFIXTURE(sub))
        ```Case42```
        ~~~swift
        let n = 1_000
        ~~~~~
        | 00012 | [Column](file:///LOCALFIXTURE) |
        # Tail
        """
        for source in [false, true] {
            let output = try await NotePDFExport.write(draft, title: source ? "source" : "formatted", source: source,
                                                       in: root, progress: Progress(totalUnitCount: -1))
            let document = try XCTUnwrap(PDFDocument(url: output))
            XCTAssertEqual(document.pageCount, 1)
            let page = try XCTUnwrap(document.page(at: 0))
            let text = try XCTUnwrap(page.string)
            for token in ["Start", "Label", "Case42", "1_000", "00012", "Column", "Tail"] {
                XCTAssertTrue(text.contains(token), token)
            }
            for token in ["LOCALFIXTURE", "AUTHFIXTURE", "# Tail"] {
                XCTAssertEqual(text.contains(token), source, token)
            }
            XCTAssertTrue(page.annotations.isEmpty)
        }
    }

    func testPrivateTargetsInEscapedAndNestedLabelsOnlyAppearInSource() async throws {
        let draft = #"""
        Start [a\]b](file:///DEMO) [Even\\](../EVENPATH)
        [c\]d](https://example.invalid/?token=QUERYVALUE)
        [Outer[Mid]End](file:///NESTPATH(x))
        [First
        Last](
          file:///MULTIPATH
        ) Tail
        [Public](https://example.invalid/info)
        """#
        for source in [false, true] {
            let output = try await NotePDFExport.write(draft, title: source ? "raw" : "print", source: source,
                                                       in: root, progress: Progress(totalUnitCount: -1))
            let pdf = try XCTUnwrap(PDFDocument(url: output))
            let text = try XCTUnwrap(pdf.string)
            for label in ["Start", "Even", "Outer[Mid]End", "First", "Last", "Tail",
                          "Public", "https://example.invalid/info"] {
                XCTAssertTrue(text.contains(label), label)
            }
            XCTAssertTrue(text.contains(source ? #"a\]b"# : "a]b"))
            XCTAssertTrue(text.contains(source ? #"c\]d"# : "c]d"))
            for token in ["DEMO", "EVENPATH", "QUERYVALUE", "NESTPATH", "MULTIPATH"] {
                XCTAssertEqual(text.contains(token), source, token)
            }
        }
    }

    func testSingleWrappedCodeLineIsCompleteAcrossPages() async throws {
        let body = String(repeating: "Q", count: 12_000)
        let output = try await NotePDFExport.write("```\n\(body)\n````\n# LastLine", title: "long", source: false,
                                                   in: root, progress: Progress(totalUnitCount: -1))
        let pdf = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertGreaterThan(pdf.pageCount, 1)
        let text = try XCTUnwrap(pdf.string)
        XCTAssertEqual(text.filter { $0 == "Q" }.count, body.count)
        XCTAssertTrue(try XCTUnwrap(pdf.page(at: pdf.pageCount - 1)?.string).contains("LastLine"))
    }

    func testSourcePrintsPunctuationAndNeverReplacesAnExistingDocument() async throws {
        let progress = Progress(totalUnitCount: -1)
        let output = try await NotePDFExport.write("# literal **value**", title: "source.txt", source: true,
                                                   in: root, progress: progress)
        let bytes = try Data(contentsOf: output)
        let text = try XCTUnwrap(PDFDocument(url: output)?.string)
        XCTAssertTrue(text.contains("# literal **value**"))
        do {
            _ = try await NotePDFExport.write("different", title: "source", source: false, in: root, progress: progress)
            XCTFail("overwrote the first output")
        } catch {
            XCTAssertEqual(try Data(contentsOf: output), bytes)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["source.pdf"])
    }

    func testCancelledOrEmptyNeverMakesAFile() async throws {
        let tracker = Progress(totalUnitCount: -1)
        tracker.cancel()
        do {
            _ = try await NotePDFExport.write("cancelled", title: "alpha", source: false, in: root, progress: tracker)
            XCTFail("ignored cancellation")
        } catch { XCTAssertTrue(error is CancellationError) }
        for empty in ["  ", "[](file:///LOCALFIXTURE)", "[](https://demo:AUTHFIXTURE@example.invalid)"] {
            do {
                _ = try await NotePDFExport.write(empty, title: "beta", source: false,
                                                  in: root, progress: Progress(totalUnitCount: -1))
                XCTFail("exported empty input")
            } catch { XCTAssertTrue(error is DocumentMarkdown.Failure) }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testCancellationAfterFirstPageRemovesPartialPDF() async throws {
        let tracker = Progress(totalUnitCount: -1)
        let observation = tracker.observe(\.completedUnitCount, options: [.new]) { progress, change in
            if let units = change.newValue, units > 0 { progress.cancel() }
        }
        defer { observation.invalidate() }
        do {
            _ = try await NotePDFExport.write(String(repeating: "Row 00012\n", count: 200), title: "interrupted",
                                              source: false, in: root, progress: tracker)
            XCTFail("ignored cancellation during pagination")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertGreaterThan(tracker.completedUnitCount, 0)
        XCTAssertLessThan(tracker.completedUnitCount, tracker.totalUnitCount)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }
}
