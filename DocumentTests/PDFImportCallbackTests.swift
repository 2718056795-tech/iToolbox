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
}
#endif
