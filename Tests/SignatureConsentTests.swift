import Foundation
import XCTest
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
@testable import ToolboxCore

final class SignatureConsentTests: XCTestCase {
    private var batch: SignatureConsent.Batch {
        .init(session: ObjectIdentifier(self), launch: UUID(), step: UUID(),
              files: ["/a/1.pdf", "/a/2.pdf"].map { URL(fileURLWithPath: $0, isDirectory: false) },
              page: 3, ink: Data([1, 2]), x: 0.5, y: 0.75, scale: 1)
    }

    // Synthetic metadata only. The URLs above are never opened.
    private func versions() throws -> [LibraryStorage.Version] {
        try [1, 2].map { inode in
            var info = stat()
            info.st_mode = mode_t(S_IFREG)
            info.st_nlink = 1
            info.st_ino = ino_t(inode)
            return try XCTUnwrap(LibraryStorage.Version(info))
        }
    }

    func testOnlyAnIntactBatchCanBeConfirmedOnce() throws {
        let input = batch, files = try versions()
        var consent = SignatureConsent()
        XCTAssertTrue(consent.request(input, versions: files))
        let request = try XCTUnwrap(consent.pending)
        XCTAssertEqual(request.count, 2)
        XCTAssertEqual(request.page, 3)
        XCTAssertTrue(consent.confirm(request, current: input, versions: files))
        XCTAssertNil(consent.pending)
        XCTAssertFalse(consent.confirm(request, current: input, versions: files))
    }

    func testCancelAndOlderAlertCannotAuthorizeAnIdenticalNewRequest() throws {
        let input = batch, files = try versions()
        var consent = SignatureConsent()
        XCTAssertTrue(consent.request(input, versions: files))
        let old = try XCTUnwrap(consent.pending)
        consent.cancel()
        XCTAssertFalse(consent.confirm(old, current: input, versions: files))
        XCTAssertTrue(consent.request(input, versions: files))
        let fresh = try XCTUnwrap(consent.pending)
        XCTAssertFalse(consent.confirm(old, current: input, versions: files))
        XCTAssertTrue(consent.confirm(fresh, current: input, versions: files))
    }

    func testAnyChangeConsumesTheRequestEvenIfRevertedLater() throws {
        let input = batch, files = try versions()
        let edits: [(inout SignatureConsent.Batch) -> Void] = [
            { $0.files.reverse() },
            { $0.files[0] = URL(fileURLWithPath: "/b/1.pdf", isDirectory: false) },
            { $0.files.removeLast() },
            { $0.files.append(URL(fileURLWithPath: "/b/3.pdf", isDirectory: false)) },
            { $0.page += 1 }, { $0.ink[1] = 3 },
            { $0.session = ObjectIdentifier(Self.self) },
            { $0.launch = UUID() }, { $0.step = UUID() },
            { $0.x += 0.1 }, { $0.y -= 0.1 }, { $0.scale += 0.1 },
        ]
        for (index, edit) in edits.enumerated() {
            var consent = SignatureConsent(), changed = input
            XCTAssertTrue(consent.request(input, versions: files))
            let request = try XCTUnwrap(consent.pending)
            edit(&changed)
            XCTAssertFalse(consent.confirm(request, current: changed, versions: files), "Edit \(index)")
            XCTAssertFalse(consent.confirm(request, current: input, versions: files))
        }
    }

    func testMissingOrReplacedFileAndEndedSessionFailClosed() throws {
        let input = batch, files = try versions()
        var consent = SignatureConsent()
        XCTAssertFalse(consent.request(input, versions: [files[0]]))
        for current in [[files[0]], [files[0], files[0]], files] {
            XCTAssertTrue(consent.request(input, versions: files))
            let request = try XCTUnwrap(consent.pending)
            XCTAssertFalse(consent.confirm(request, current: current == files ? nil : input, versions: current))
            XCTAssertNil(consent.pending)
        }
    }

    func testNoPromptForSingleFileOrInvalidInput() throws {
        let files = try versions()
        var consent = SignatureConsent(), input = batch
        input.files.removeLast()
        XCTAssertFalse(consent.request(input, versions: [files[0]]))
        input = batch
        input.page = 0
        XCTAssertFalse(consent.request(input, versions: files))
        input = batch
        input.ink.removeAll()
        XCTAssertFalse(consent.request(input, versions: files))
        XCTAssertNil(consent.pending)
    }
}
