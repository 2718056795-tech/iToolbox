import Foundation
import XCTest
@testable import ToolboxCore

final class PDFDiffTests: XCTestCase {
    func testIdenticalDocumentsHaveNoChanges() {
        let pages = ["合同 金额 1,250.00\n日期 2026-01-01", "第二页"]
        let report = PDFDiff.compare(before: pages, after: pages)
        XCTAssertEqual(report.addedCount, 0)
        XCTAssertEqual(report.removedCount, 0)
        XCTAssertEqual(report.modifiedCount, 0)
        XCTAssertTrue(report.changedPages.isEmpty)
        XCTAssertTrue(report.pages.allSatisfy { !$0.changed })
    }

    func testSingleLineAmountChangeIsAModificationWithWordSpans() {
        let report = PDFDiff.compare(
            before: ["应付 1,250.00\n备注 已核对"],
            after: ["应付 1,480.00\n备注 已核对"]
        )
        XCTAssertEqual(report.modifiedCount, 1)
        XCTAssertEqual(report.changedPages, [1])
        let hunk = report.pages[0].hunks.first { $0.kind == .modified }
        XCTAssertEqual(hunk?.before, "应付 1,250.00")
        XCTAssertEqual(hunk?.after, "应付 1,480.00")
        XCTAssertTrue(hunk?.spans.contains { $0.kind == .removed && $0.text.contains("1") } == true
                      || hunk?.spans.contains { $0.kind == .modified } == true
                      || hunk?.spans.contains { $0.kind != .unchanged } == true)
        XCTAssertTrue(report.markdown.contains("1,480.00"))
    }

    func testAddedAndRemovedPagesAndBlankNormalization() {
        let report = PDFDiff.compare(
            before: ["保留", "旧页"],
            after: ["保留", "", "新页"]
        )
        XCTAssertEqual(report.pages.count, 3)
        XCTAssertTrue(report.changedPages.contains(2))
        XCTAssertTrue(report.changedPages.contains(3))
        XCTAssertGreaterThan(report.removedCount + report.addedCount + report.modifiedCount, 0)
        let spaced = PDFDiff.compare(before: ["金额   12"], after: ["金额 12"], ignoreWhitespace: true)
        XCTAssertTrue(spaced.changedPages.isEmpty)
        let strict = PDFDiff.compare(before: ["金额   12"], after: ["金额 12"], ignoreWhitespace: false)
        XCTAssertEqual(strict.modifiedCount, 1)
    }

    func testChineseInsertionIsReportedAsAdded() {
        let report = PDFDiff.compare(before: ["甲方"], after: ["甲方\n乙方确认"])
        XCTAssertEqual(report.addedCount, 1)
        XCTAssertTrue(report.pages[0].hunks.contains { $0.kind == .added && $0.after == "乙方确认" })
        XCTAssertTrue(report.markdown.contains("乙方确认"))
    }

    func testLargeChangesKeepBothInputsWithoutAnUnboundedTrace() {
        for n in [260, 1500, 8000] {
            let old = String(repeating: "甲", count: n)
            let new = String(repeating: "乙", count: n)
            let report = PDFDiff.compare(before: [old], after: [new])
            let spans = report.pages[0].hunks[0].spans
            XCTAssertEqual(spans.filter { $0.kind != .added }.map(\.text).joined(), old)
            XCTAssertEqual(spans.filter { $0.kind != .removed }.map(\.text).joined(), new)
        }
        let source = (1...600).map(String.init)
        let target = (601...1200).map(String.init)
        let report = PDFDiff.compare(before: [source.joined(separator: "\n")], after: [target.joined(separator: "\n")])
        XCTAssertEqual(report.pages.first?.hunks.map(\.before), source)
        XCTAssertEqual(report.pages.first?.hunks.map(\.after), target)
    }
}
