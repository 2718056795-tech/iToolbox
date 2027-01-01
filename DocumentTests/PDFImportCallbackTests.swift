#if targetEnvironment(simulator)
import SwiftUI
import UIKit
import XCTest
@testable import iToolbox

final class PDFImportCallbackTests: XCTestCase {
    @MainActor
    private func pdf(_ name: String, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(name + ".pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400))
        try renderer.writePDF(to: url) { context in
            context.beginPage()
            (name as NSString).draw(at: CGPoint(x: 24, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 18)])
        }
        return url
    }

    @MainActor
    func testOldCancelAndErrorBeforeHostUpdateDoNotClearRevisionRequest() throws {
        let job = PDFToolSession()
        let host = ImportPicker.Host()
        defer { host.invalidate() }
        for cancel in [true, false] {
            job.pick(.first)
            let old = try XCTUnwrap(job.route)
            host.request(job.documentImport().picker)
            job.pick(.second)
            let revision = try XCTUnwrap(job.route)
            // Intentionally do not call host.request until the old delegate returns.
            if cancel { host.cancel(old.id) } else { host.picked([], for: old.id) }
            XCTAssertEqual(job.route?.id, revision.id)
            XCTAssertNil(job.issue)
            XCTAssertFalse(job.busy)
            host.request(job.documentImport().picker)
            host.cancel(revision.id)
            XCTAssertNil(job.route)
        }
    }

    @MainActor
    func testOldOriginalFileBeforeHostUpdateCannotReplaceRevision() async throws {
        let directory = try DocumentDisk.job()
        defer { DocumentDisk.clean(directory) }
        let original = try pdf("Original", in: directory)
        let revision = try pdf("Revision", in: directory)
        let job = PDFToolSession()
        let host = ImportPicker.Host()
        defer { host.invalidate() }
        job.pick(.first)
        let old = try XCTUnwrap(job.route)
        let previous = job.documentImport { XCTFail("旧回调不得重置对比结果") }
        host.request(previous.picker)
        job.pick(.second)
        let current = try XCTUnwrap(job.route)
        host.picked([original], for: old.id)
        XCTAssertEqual(job.route?.id, current.id)
        XCTAssertFalse(job.busy)
        XCTAssertNil(job.issue)
        XCTAssertNil(job.first)
        XCTAssertNil(job.second)

        let loaded = expectation(description: "Revision loaded")
        let next = job.documentImport { loaded.fulfill() }
        host.request(next.picker)
        host.picked([revision], for: current.id)
        XCTAssertNil(job.route)
        await fulfillment(of: [loaded], timeout: 5)
        XCTAssertNil(job.first)
        XCTAssertEqual(job.second?.name, "Revision.pdf")
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(job.second).url), try Data(contentsOf: revision))
        XCTAssertNil(job.issue)
    }

    @MainActor
    func testFolderDeliveryUsesCapturedRequestAfterRouteClearsAndOnlyOnce() async throws {
        let directory = try DocumentDisk.job()
        defer { DocumentDisk.clean(directory) }
        let item = ImportItem.document(try pdf("Current", in: directory), format: .pdf)
        let job = PDFToolSession()
        job.pick(.second, via: .folder)
        let previous = job.documentImport { XCTFail("旧文件夹回调不应生效") }
        job.route = nil
        job.pick(.first, via: .folder)
        let loaded = expectation(description: "Current folder file loaded")
        let current = job.documentImport { loaded.fulfill() }
        job.route = nil
        previous.receive([])
        previous.receive([item])
        XCTAssertNil(job.issue)
        XCTAssertFalse(job.busy)
        current.receive([item])
        await fulfillment(of: [loaded], timeout: 5)
        XCTAssertEqual(job.first?.name, "Current.pdf")
        XCTAssertNil(job.second)
        current.receive([item])
        XCTAssertFalse(job.busy)
        XCTAssertNil(job.issue)
    }

    @MainActor
    private func finish(_ job: PDFToolSession) async throws {
        for _ in 0..<500 {
            if !job.busy { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("PDF import did not finish")
    }

    @MainActor
    func testSameNameFailureRequiresExplicitReuseBeforeProcessing() async throws {
        let directory = try DocumentDisk.job()
        defer { DocumentDisk.clean(directory) }
        let valid = try pdf("Invoice", in: directory)
        let original = try Data(contentsOf: valid)
        let job = PDFToolSession(input: try await PDFToolFile.load(.picked(valid, format: .pdf)))
        let held = try XCTUnwrap(job.first?.url)
        // Keep only the session's private copy and replace the same external path.
        try Data("not a PDF".utf8).write(to: valid, options: .atomic)
        job.pick()
        let host = ImportPicker.Host()
        defer { host.invalidate() }
        host.request(job.documentImport { XCTFail("Invalid PDF replaced the previous input") }.picker)
        host.picked([valid], for: try XCTUnwrap(job.route).id)
        try await finish(job)
        XCTAssertNil(job.first)
        XCTAssertFalse(try XCTUnwrap(job.replacementIssues[.first]).isEmpty)
        XCTAssertEqual(try Data(contentsOf: held), original)
        job.exportReport({ "stale report" }, named: "stale.md")
        XCTAssertFalse(job.busy)
        XCTAssertNil(job.share)

        job.pick()
        host.request(job.documentImport().picker)
        host.cancel(try XCTUnwrap(job.route).id)
        XCTAssertNil(job.first)
        XCTAssertNotNil(job.replacementIssues[.first])
        job.keepPrevious(.first)
        XCTAssertEqual(job.first?.url, held)
        XCTAssertTrue(job.replacementIssues.isEmpty)
        job.exportReport({ "confirmed" }, named: "report.md")
        try await finish(job)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(job.share).url), Data("confirmed".utf8))
    }

    @MainActor
    func testEachFailedSideRequiresItsOwnDecisionAndReplacementClearsOnlyThatSide() async throws {
        let directory = try DocumentDisk.job()
        defer { DocumentDisk.clean(directory) }
        let file = try pdf("Statement", in: directory)
        let previous = try Data(contentsOf: file)
        let job = PDFToolSession(input: try await PDFToolFile.load(.picked(file, format: .pdf)))
        let left = try XCTUnwrap(job.first?.url)
        job.pick(.second)
        job.route = nil
        job.receive([.picked(file, format: .pdf)])
        try await finish(job)
        let right = try XCTUnwrap(job.second?.url)
        let host = ImportPicker.Host()
        defer { host.invalidate() }
        job.pick(.second)
        host.request(job.documentImport().picker)
        host.picked([], for: try XCTUnwrap(job.route).id)
        XCTAssertEqual(job.first?.url, left)
        XCTAssertNil(job.second)
        XCTAssertNotNil(job.replacementIssues[.second])

        job.pick(.first, via: .folder)
        let failed = job.documentImport()
        job.route = nil
        failed.receive([.picked(file, format: .pdf), .picked(file, format: .pdf)])
        XCTAssertNil(job.first)
        XCTAssertNil(job.second)
        XCTAssertEqual(job.replacementIssues.count, 2)
        let updated = try Data(contentsOf: pdf("Revision", in: directory))
        XCTAssertNotEqual(previous, updated)
        try updated.write(to: file, options: .atomic)
        job.pick(.first, via: .folder)
        let retry = job.documentImport()
        job.route = nil
        failed.receive([.picked(file, format: .pdf)])
        XCTAssertFalse(job.busy)
        retry.receive([.picked(file, format: .pdf)])
        try await finish(job)
        let replacement = try XCTUnwrap(job.first)
        XCTAssertNotEqual(replacement.url, left)
        XCTAssertEqual(replacement.name, file.lastPathComponent)
        XCTAssertEqual(try Data(contentsOf: replacement.url), try Data(contentsOf: file))
        XCTAssertEqual(try Data(contentsOf: replacement.url), updated)
        XCTAssertNil(job.second)
        XCTAssertNil(job.replacementIssues[.first])
        XCTAssertNotNil(job.replacementIssues[.second])
        job.keepPrevious(.first)
        XCTAssertNil(job.second)
        job.keepPrevious(.second)
        XCTAssertEqual(job.second?.url, right)
        XCTAssertEqual(try Data(contentsOf: right), previous)
        XCTAssertTrue(job.replacementIssues.isEmpty)
    }

    @MainActor
    func testCancellingPickerKeepsInputButStoppingASelectedReplacementRequiresReview() async throws {
        let directory = try DocumentDisk.job()
        defer { DocumentDisk.clean(directory) }
        let file = try pdf("Source", in: directory)
        let job = PDFToolSession(input: try await PDFToolFile.load(.picked(file, format: .pdf)))
        let original = try XCTUnwrap(job.first?.url)
        let host = ImportPicker.Host()
        defer { host.invalidate() }
        job.pick()
        host.request(job.documentImport().picker)
        host.cancel(try XCTUnwrap(job.route).id)
        XCTAssertEqual(job.first?.url, original)
        XCTAssertTrue(job.replacementIssues.isEmpty)

        job.pick()
        job.route = nil
        job.receive([.picked(file, format: .pdf)]) { XCTFail("Stopped import must not commit") }
        XCTAssertTrue(job.busy)
        job.cancel()
        XCTAssertNil(job.first)
        XCTAssertNotNil(job.replacementIssues[.first])
        job.keepPrevious(.first)
        XCTAssertEqual(job.first?.url, original)
    }
}
#endif
