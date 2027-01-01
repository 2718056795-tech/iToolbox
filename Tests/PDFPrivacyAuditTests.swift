import Foundation
import XCTest
@testable import ToolboxCore

final class PDFPrivacyAuditTests: XCTestCase {
    func testEmptySnapshotIsLowRiskAndListsEveryField() {
        let report = PDFPrivacyAudit.audit(.init())
        XCTAssertEqual(report.risk, .low)
        XCTAssertEqual(report.exposedCount, 0)
        XCTAssertEqual(report.findings.map(\.kind), PDFPrivacyAudit.Kind.allCases)
        XCTAssertTrue(report.findings.allSatisfy { !$0.exposed })
        XCTAssertTrue(report.markdown.contains("风险等级：低"))
    }

    func testAuthorAnnotationsAndFormsRaiseHighRisk() {
        let report = PDFPrivacyAudit.audit(.init(
            author: "  财务  ",
            creator: "Pages",
            annotationCount: 2,
            linkCount: 1,
            formFieldCount: 3
        ))
        XCTAssertEqual(report.risk, .high)
        XCTAssertEqual(report.exposedCount, 5)
        XCTAssertEqual(report.findings.first { $0.kind == .author }?.detail, "财务")
        XCTAssertEqual(report.findings.first { $0.kind == .annotations }?.detail, "2 条")
        XCTAssertEqual(report.findings.first { $0.kind == .forms }?.detail, "3 个")
        XCTAssertTrue(report.markdown.contains("作者：有。财务"))
    }

    func testTitleWithoutAuthorIsMediumRisk() {
        let report = PDFPrivacyAudit.audit(.init(title: "季度说明", producer: "iToolbox"))
        XCTAssertEqual(report.risk, .medium)
        XCTAssertEqual(report.exposedCount, 2)
        XCTAssertEqual(report.findings.first { $0.kind == .title }?.risk, .medium)
    }

    func testSharedSummaryOmitsMetadataAndFullReportTreatsItAsPlainText() {
        let report = PDFPrivacyAudit.audit(.init(author: "FixtureAuthor\n![link](outside)",
                                                title: "<tag> & text", extendedMetadataCount: 2,
                                                hasAttachments: true))
        XCTAssertEqual(report.risk, .high)
        XCTAssertEqual(report.exposedCount, 4)
        let summary = report.markdown(includingValues: false)
        XCTAssertFalse(summary.contains("FixtureAuthor"))
        XCTAssertFalse(summary.contains("outside"))
        XCTAssertTrue(summary.contains("2 处"))
        XCTAssertTrue(summary.contains("检测到附件结构"))
        XCTAssertTrue(report.markdown.contains("FixtureAuthor"))
        XCTAssertFalse(report.markdown.contains("!["))
        XCTAssertFalse(report.markdown.contains("<tag>"))
        XCTAssertFalse(report.markdown.contains("\n!"))
    }

    func testScrubSummaryCountsOnlyFieldsThatDisappeared() {
        let before = PDFPrivacyAudit.Snapshot(
            author: "财务", title: "季度说明", creator: "Pages",
            created: "2026-01-02", annotationCount: 2, linkCount: 1, formFieldCount: 1
        )
        let after = PDFPrivacyAudit.Snapshot(creator: "Pages")
        let summary = PDFPrivacyAudit.compare(before: before, after: after)
        XCTAssertEqual(summary.clearedCount, 6)
        XCTAssertEqual(summary.confirmation, "已清除 6 项隐私字段。")
        XCTAssertEqual(summary.after.exposedCount, 1)
        XCTAssertEqual(summary.after.risk, .low)
    }

    func testScrubSummarySaysWhenNothingWasExposed() {
        let summary = PDFPrivacyAudit.compare(before: .init(), after: .init())
        XCTAssertEqual(summary.clearedCount, 0)
        XCTAssertEqual(summary.confirmation, "没有可清除的隐私字段。")
    }
}
