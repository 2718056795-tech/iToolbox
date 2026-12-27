#if targetEnvironment(simulator)
import PDFKit
import UIKit
import XCTest
@testable import iToolbox

/// Exercise real PDF preparation and lifecycle without opening AirPrint in CI.
@MainActor
private final class PrintPreviewRecorder: PrintActionPresenting {
    var available = true
    var willPresent = true
    var urls = [URL]()
    var name: String?
    weak var source: UIView?
    var completion: (@MainActor (Error?) -> Void)?
    var clears = 0

    func present(_ item: PrintActionItem, from anchor: UIView,
                 completion: @escaping @MainActor (Error?) -> Void) throws -> Bool {
        urls.append(item.url)
        name = item.name
        source = anchor
        self.completion = completion
        return willPresent
    }

    func clear() {
        completion = nil
        clears += 1
    }
}

final class PrintActionTests: XCTestCase {
    private func makePDF(in folder: URL) throws -> URL {
        let url = folder.appending(path: "Print test.PDF")
        let bounds = CGRect(x: 0, y: 0, width: 300, height: 400)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: url) { context in
            for offset in [20, 40] {
                context.beginPage()
                context.cgContext.fill(CGRect(x: offset, y: 20, width: 40, height: 50))
            }
        }
        return url
    }

    /// Preserve exact PDF flags and appearance streams across platforms.
    /// Page two has selectable text under the optional annotation.
    private func sample(catalog: String = "", annotation: String? = nil, pageKeys: String = "") -> Data {
        func stream(_ content: String, attributes: String = "") -> String {
            "<< \(attributes) /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
        }
        let annotations = annotation == nil ? "" : "/Annots [7 0 R]"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R \(catalog) >>",
            "<< /Type /Pages /Count 2 /Kids [3 0 R 4 0 R] /MediaBox [0 0 300 400] >>",
            "<< /Type /Page /Parent 2 0 R /Resources << >> >>",
            "<< /Type /Page /Parent 2 0 R /Resources << /Font << /F1 5 0 R >> >> /Contents 6 0 R \(annotations) \(pageKeys) >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            stream("BT /F1 16 Tf 40 155 Td (COVERED SAMPLE) Tj ET"),
            "<< /Type /Annot /Rect [30 140 250 185] /P 4 0 R \(annotation ?? "/Subtype /Square") >>",
            stream("0 g 0 0 220 45 re f", attributes: "/Type /XObject /Subtype /Form /BBox [0 0 220 45] /Resources << >>"),
            "<< /FT /Tx /T (Example) /V (Field) >>",
            "<< /Type /OCG /Name (Layer) /Usage << /Print << /PrintState /OFF >> >> >>",
            stream("<metadata>ITB-FIXTURE-ONLY</metadata>", attributes: "/Type /Metadata /Subtype /XML"),
        ]
        var body = "%PDF-1.7\n"
        var table = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (index, object) in objects.enumerated() {
            table += String(format: "%010d 00000 n \n", body.utf8.count)
            body += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let offset = body.utf8.count
        body += "\(table)trailer\n<< /Root 1 0 R /Size \(objects.count + 1) >>\nstartxref\n\(offset)\n%%EOF\n"
        return Data(body.utf8)
    }

    private func protectedPDF(in folder: URL, permissions: CGPDFAccessPermissions) throws -> URL {
        let url = folder.appending(path: UUID().uuidString + ".pdf")
        let options: [String: Any] = [
            kCGPDFContextOwnerPassword as String: "owner",
            kCGPDFContextAccessPermissions as String: permissions.rawValue,
        ]
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, options as CFDictionary))
        context.beginPDFPage(nil)
        context.fill(CGRect(x: 20, y: 70, width: 100, height: 30))
        context.endPDFPage()
        context.closePDF()
        return url
    }

    func testPrintableAndCopyableAreDifferentPermissions() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let copyOnly = try protectedPDF(in: folder, permissions: .allowsContentCopying)
        let readable = try XCTUnwrap(PDFDocument(url: copyOnly))
        XCTAssertFalse(readable.isLocked)
        XCTAssertTrue(readable.allowsCopying)
        XCTAssertFalse(readable.allowsPrinting)
        do {
            _ = try await PrintActionItem.prepare(copyOnly)
            XCTFail("Accepted a readable PDF with printing prohibited")
        } catch let failure as PrintActionFailure {
            XCTAssertEqual(failure, .restricted)
        }

        let printOnly = try protectedPDF(in: folder, permissions: [.allowsLowQualityPrinting, .allowsHighQualityPrinting])
        let printable = try XCTUnwrap(PDFDocument(url: printOnly))
        XCTAssertFalse(printable.allowsCopying)
        XCTAssertTrue(printable.allowsPrinting)
        XCTAssertEqual(try PDFPrintPolicy.inspect(printOnly), .fullQuality)
        let item = try await PrintActionItem.prepare(printOnly)
        defer { withExtendedLifetime(item) {} }
        XCTAssertEqual(try Data(contentsOf: printOnly), try Data(contentsOf: item.url))
    }

    func testUnrestrictedPrintingRequiresBothGrants() throws {
        for permissions: CGPDFAccessPermissions in [[], .allowsContentCopying, .allowsHighQualityPrinting] {
            XCTAssertThrowsError(try PrintActionItem.checkPrintPermissions(permissions)) {
                XCTAssertEqual($0 as? PrintActionFailure, .restricted)
            }
        }
        XCTAssertThrowsError(try PrintActionItem.checkPrintPermissions(.allowsLowQualityPrinting)) {
            XCTAssertEqual($0 as? PrintActionFailure, .limitedQuality)
        }
        try PrintActionItem.checkPrintPermissions([.allowsLowQualityPrinting, .allowsHighQualityPrinting])
        XCTAssertThrowsError(try PrintActionItem.checkDeclaredPermissions(.unverified)) {
            XCTAssertEqual($0 as? PrintActionFailure, .unverified)
        }
        XCTAssertThrowsError(try PrintActionItem.checkDeclaredPermissions(.denied)) {
            XCTAssertEqual($0 as? PrintActionFailure, .restricted)
        }
    }

    @MainActor
    func testLowResolutionOnlyCannotBeHandedToAnUnrestrictedPrinter() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        // The Quartz write/read round trip reported high-quality access in CI.
        // Use an independent, fixed single-rectangle PDF with known permissions.
        // PyMuPDF 1.26.6, AES-128, owner password, empty user password,
        // permissions=PDF_PERM_PRINT only (R4, P=-3900). Cross-checked with pypdf.
        let bytes = try XCTUnwrap(Data(base64Encoded: """
            JVBERi0xLjcKJcK1wrYKCjEgMCBvYmoKPDwvVHlwZS9DYXRhbG9nL1BhZ2VzIDIgMCBSPj4KZW5k
            b2JqCgoyIDAgb2JqCjw8L1R5cGUvUGFnZXMvQ291bnQgMS9LaWRzWzQgMCBSXT4+CmVuZG9iagoK
            MyAwIG9iago8PD4+CmVuZG9iagoKNCAwIG9iago8PC9UeXBlL1BhZ2UvTWVkaWFCb3hbMCAwIDMw
            MCA0MDBdL1JvdGF0ZSAwL1Jlc291cmNlcyAzIDAgUi9QYXJlbnQgMiAwIFIvQ29udGVudHNbNSAw
            IFJdPj4KZW5kb2JqCgo1IDAgb2JqCjw8L0xlbmd0aCA2ND4+CnN0cmVhbQp74Abkx81MREsETqES
            BsX6F6vPMvujhojzCsT/A/H7s2gB5DHSRODTFJkIvVRDIxcDE665DzJ6yBNzgfu6VHCoCmVuZHN0
            cmVhbQplbmRvYmoKCnhyZWYKMCA2CjAwMDAwMDAwMDAgNjU1MzUgZiAKMDAwMDAwMDAxNiAwMDAw
            MCBuIAowMDAwMDAwMDYyIDAwMDAwIG4gCjAwMDAwMDAxMTQgMDAwMDAgbiAKMDAwMDAwMDEzNSAw
            MDAwMCBuIAowMDAwMDAwMjQyIDAwMDAwIG4gCgp0cmFpbGVyCjw8L1NpemUgNi9Sb290IDEgMCBS
            L0lEWzwyRUMyODBDMzhBNTFDMjkwQzJCMjI5NkU3QTc0MDhDMz48NDM0MTg4RDUxMjc5RTkzREZB
            M0QxQTk0MjNFOTRCREU+XS9FbmNyeXB0PDwvRmlsdGVyL1N0YW5kYXJkL1IgNC9WIDQvTGVuZ3Ro
            IDEyOC9QIC0zOTAwL0VuY3J5cHRNZXRhZGF0YSB0cnVlL1N0bUYvU3RkQ0YvU3RyRi9TdGRDRi9D
            Rjw8L1N0ZENGPDwvQXV0aEV2ZW50L0RvY09wZW4vQ0ZNL0FFU1YyL0xlbmd0aCAxNj4+Pj4vTzww
            Rjk4REZCNTJFMTk0Nzg2M0M3MkEwMjM1M0I5RkM4ODdEMjE4OUJBRkYyQkFEQzc3NDA2QTY2RTU2
            MkUwMjdFPi9VPEU4NzFDQURGOEQ3NEE2Rjk5Q0EzOUVGOTA0MTY2RkREMjhCRjRFNUU0RTc1OEE0
            MTY0MDA0RTU2RkZGQTAxMDg+Pj4+PgpzdGFydHhyZWYKMzU1CiUlRU9GCg==
            """, options: .ignoreUnknownCharacters))
        let source = folder.appending(path: "low-print.pdf")
        try bytes.write(to: source)
        let raw = try XCTUnwrap(CGPDFDocument(source as CFURL))
        XCTAssertTrue(raw.isEncrypted)
        XCTAssertTrue(raw.isUnlocked)
        XCTAssertEqual(raw.numberOfPages, 1)
        XCTAssertTrue(raw.accessPermissions.contains(.allowsLowQualityPrinting))
        // On iOS 26.5 Quartz may report both grants for this low-only file.
        XCTAssertEqual(PDFPrintPolicy.standardPermissionBits(in: bytes), -3900)
        let declared = try PDFPrintPolicy.inspect(source)
        XCTAssertEqual(declared, .lowQualityOnly)
        XCTAssertThrowsError(try PrintActionItem.checkDeclaredPermissions(declared)) {
            XCTAssertEqual($0 as? PrintActionFailure, .limitedQuality)
        }
        do {
            _ = try await PrintActionItem.prepare(source)
            XCTFail("Unrestricted print handoff from low-resolution-only PDF")
        } catch let failure as PrintActionFailure {
            XCTAssertTrue(failure == .limitedQuality || failure == .restricted)
        }

        let preview = PrintPreviewRecorder()
        defer { preview.completion?(nil) }
        let session = PrintActionSession(presenter: preview)
        let anchor = UIView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        defer { withExtendedLifetime(anchor) {} }
        session.anchor = anchor
        session.start(source)
        await session.preparation?.value
        XCTAssertTrue(session.failure == .limitedQuality || session.failure == .restricted)
        XCTAssertTrue(preview.urls.isEmpty)
        XCTAssertFalse(session.busy)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    @MainActor
    func testScreenOnlyCoverOnLaterPageNeverReachesPrinter() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let source = folder.appending(path: "screen-only.pdf")
        let bytes = sample(annotation: "/Subtype /Square /F 0 /IC [0 0 0] /AP << /N 8 0 R >>")
        try bytes.write(to: source)
        let pdf = try XCTUnwrap(PDFDocument(url: source))
        let page = try XCTUnwrap(pdf.page(at: 1))
        let cover = try XCTUnwrap(page.annotations.first)
        XCTAssertTrue(page.string?.contains("COVERED") == true)
        XCTAssertTrue(cover.shouldDisplay)
        XCTAssertFalse(cover.shouldPrint)
        XCTAssertTrue(cover.hasAppearanceStream)

        let preview = PrintPreviewRecorder()
        defer { preview.completion?(nil) }
        let session = PrintActionSession(presenter: preview)
        let anchor = UIView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        defer { withExtendedLifetime(anchor) {} }
        session.anchor = anchor
        session.start(source)
        await session.preparation?.value
        XCTAssertEqual(session.failure, .screenOnly(2))
        XCTAssertTrue(session.failure?.notice.contains("2") == true)
        XCTAssertTrue(preview.urls.isEmpty)
        XCTAssertFalse(session.busy)
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["screen-only.pdf"])
    }

    func testFormWithoutWidgetOptionalLayersAndPrintActionsAreRejected() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        for catalog in ["/AcroForm << /Fields [9 0 R] >>",
                        "/OCProperties << /OCGs [10 0 R] /D << /Order [10 0 R] >> >>",
                        "/AA << /WP << /S /GoTo /D [3 0 R /Fit] >> >>"] {
            let source = folder.appending(path: UUID().uuidString + ".pdf")
            try sample(catalog: catalog).write(to: source)
            let pdf = try XCTUnwrap(PDFDocument(url: source))
            XCTAssertEqual(pdf.page(at: 1)?.annotations.count, 0)
            do {
                _ = try await PrintActionItem.prepare(source)
                XCTFail("Unexpected print access to interactive document")
            } catch let failure as PrintActionFailure {
                XCTAssertEqual(failure, .interactive)
            }
        }
    }

    func testCopiesCannotDetourAroundOriginalCatalogProtection() throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        for root in ["/OCProperties << /OCGs [10 0 R] /D << /OFF [10 0 R] >> >>",
                     "/AcroForm << /Fields [9 0 R] >>", "/OpenAction << /S /SetOCGState >>",
                     "/Names << /EmbeddedFiles << /Names [] >> >>"] {
            let source = folder.appending(path: UUID().uuidString + ".pdf")
            let input = sample(catalog: root)
            try input.write(to: source)
            let pages = try PDFProcessor.inspect(source, name: "fixture")
            var leaf = try XCTUnwrap(pages.last)
            leaf.rotation = 90
            let output = try DocumentDisk.directory(folder.appending(path: UUID().uuidString))
            for format in [PDFOutput.combined, .split, .compressed, .images, .searchable, .text] {
                XCTAssertThrowsError(try PDFProcessor.export([leaf], as: format, to: output,
                                                              progress: Progress(totalUnitCount: 1))) { failure in
                    guard case PDFProcessor.Failure.covered(1) = failure else {
                        return XCTFail("Unexpected rewrite failure: \(failure)")
                    }
                }
                XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
                XCTAssertEqual(try Data(contentsOf: source), input)
            }
        }
    }

    func testPrivacyChecksCatalogAndPageMetadataBeforePublishing() throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let input = folder.appending(path: "metadata.pdf")
        let output = folder.appending(path: "clean.pdf")
        let bytes = sample(catalog: "/Metadata 11 0 R", pageKeys: "/Metadata 11 0 R")
        try bytes.write(to: input)
        XCTAssertEqual(try PDFPrivacyFile.snapshot(at: input).extendedMetadataCount, 2)
        let result = try PDFPrivacyFile.scrub(input, removeAnnotations: false, to: output)
        XCTAssertTrue(result.before.findings.contains { $0.kind == .extendedMetadata && $0.exposed })
        XCTAssertEqual(try PDFPrivacyFile.snapshot(at: output).extendedMetadataCount, 0)
        let pdf = try XCTUnwrap(PDFDocument(url: output))
        XCTAssertTrue(pdf.page(at: 1)?.string?.contains("COVERED SAMPLE") == true)
        XCTAssertNil(try Data(contentsOf: output).range(of: Data("ITB-FIXTURE-ONLY".utf8)))
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }

    func testPrivacyDetectsNonWidgetFieldsAndDoesNotPublishWithAttachments() throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let input = folder.appending(path: "files.pdf")
        let output = folder.appending(path: "clean.pdf")
        let bytes = sample(catalog: "/AcroForm << /Fields [9 0 R] >> /Names << /EmbeddedFiles << /Names [] >> >>")
        try bytes.write(to: input)
        let inspected = try PDFPrivacyFile.snapshot(at: input)
        XCTAssertTrue(inspected.hasAttachments)
        XCTAssertEqual(inspected.formFieldCount, 1)
        for remove in [false, true] {
            XCTAssertThrowsError(try PDFPrivacyFile.scrub(input, removeAnnotations: remove, to: output))
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        }
        XCTAssertEqual(try Data(contentsOf: input), bytes)
    }

    func testRemovingASecondPageMaskDoesNotProduceAShareableCopy() throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let output = folder.appending(path: "unsafe-copy.pdf")
        for kind in ["Ink", "Stamp", "Circle", "FreeText", "Link", "Widget /FT /Tx", "Widget /FT /Sig", "Redact"] {
            let source = folder.appending(path: UUID().uuidString + ".pdf")
            let bytes = sample(annotation: "/Subtype /\(kind) /F 4 /AP << /N 8 0 R >>")
            try bytes.write(to: source)
            XCTAssertThrowsError(try PDFPrivacyFile.scrub(source, removeAnnotations: true, to: output), kind)
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path), kind)
            XCTAssertEqual(try Data(contentsOf: source), bytes)
        }
    }

    func testAppearanceAndWidgetChecksPreservePlainNavigationLinks() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let link = "/Subtype /Link /Dest [3 0 R /Fit]"
        let plain = folder.appending(path: "plain.pdf")
        let data = sample(catalog: "/OpenAction [3 0 R /Fit]", annotation: "\(link) /Border [0 0 0]")
        try data.write(to: plain)
        let item = try await PrintActionItem.prepare(plain)
        defer { withExtendedLifetime(item) {} }
        XCTAssertEqual(try Data(contentsOf: item.url), data)

        for annotation in ["\(link) /Border [0 0 22]", "\(link) /AP << /N 8 0 R >>",
                           "/Subtype /Widget /FT /Tx /T (Field)", "/Subtype /Redact /F 4",
                           "/Subtype /Square /F 4 /AP << /N 8 0 R >>", "/Subtype /Unrecognized /F 4"] {
            let source = folder.appending(path: UUID().uuidString + ".pdf")
            try sample(annotation: annotation).write(to: source)
            do {
                _ = try await PrintActionItem.prepare(source)
                XCTFail("Unexpected print access with an unresolved annotation")
            } catch let failure as PrintActionFailure {
                XCTAssertTrue(failure == .unsafePage(2) || failure == .screenOnly(2))
            }
        }
    }

    @MainActor
    func testPreviewKeepsSnapshotUntilDismissalAndForwardsAnchor() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let source = try makePDF(in: folder)
        let original = try Data(contentsOf: source)
        let preview = PrintPreviewRecorder()
        defer { preview.completion?(nil) }
        let session = PrintActionSession(presenter: preview)
        let anchor = UIView(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        session.anchor = anchor
        session.start(source)
        session.start(source)
        await session.preparation?.value
        XCTAssertTrue(session.busy)
        XCTAssertNil(session.failure)
        XCTAssertTrue(preview.source === anchor)
        XCTAssertEqual(preview.urls.count, 1)
        XCTAssertEqual(preview.name, source.lastPathComponent)
        let snapshot = try XCTUnwrap(preview.urls.first)
        XCTAssertNotEqual(snapshot.deletingLastPathComponent().path, folder.path)
        XCTAssertEqual(try Data(contentsOf: source), original)
        // Simulate the source preview being closed while UIKit still reads the job.
        session.cancelPreparation()
        DocumentDisk.clean(folder)
        XCTAssertEqual(try Data(contentsOf: snapshot), original)
        XCTAssertEqual(PDFDocument(url: snapshot)?.pageCount, 2)
        let other = PrintActionSession(presenter: PrintPreviewRecorder())
        other.start(source)
        XCTAssertEqual(other.failure, .busy)
        preview.completion?(nil)
        XCTAssertFalse(session.busy)
        XCTAssertNil(session.failure)
        XCTAssertEqual(preview.clears, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshot.path))
    }

    @MainActor
    func testFailedPresentationPrinterErrorAndLateCallback() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let source = try makePDF(in: folder)
        let preview = PrintPreviewRecorder()
        defer { preview.completion?(nil) }
        let session = PrintActionSession(presenter: preview)
        let anchor = UIView()
        defer { withExtendedLifetime(anchor) {} }
        session.anchor = anchor
        preview.willPresent = false
        session.start(source)
        await session.preparation?.value
        XCTAssertEqual(session.failure, .presentation)
        XCTAssertFalse(session.busy)
        let failed = try XCTUnwrap(preview.urls.first)
        XCTAssertFalse(FileManager.default.fileExists(atPath: failed.path))
        session.dismissFailure()
        XCTAssertNil(session.failure)

        preview.willPresent = true
        session.start(source)
        await session.preparation?.value
        let previous = try XCTUnwrap(preview.completion)
        previous(CocoaError(.fileReadUnknown))
        XCTAssertEqual(session.failure, .printer)
        XCTAssertFalse(session.busy)

        session.start(source)
        await session.preparation?.value
        previous(nil)
        XCTAssertTrue(session.busy)
        XCTAssertNil(session.failure)
        preview.completion?(nil)
        XCTAssertEqual(preview.clears, 3)
        XCTAssertFalse(session.busy)
        XCTAssertTrue(preview.urls.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }

    @MainActor
    func testAvailabilityCancellationMissingAnchorAndInvalidFiles() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let source = try makePDF(in: folder)
        XCTAssertTrue(PrintAction(url: source, compact: true).compact)
        XCTAssertFalse(PrintAction(url: source).compact)
        let preview = PrintPreviewRecorder()
        defer { preview.completion?(nil) }
        let session = PrintActionSession(presenter: preview)
        preview.available = false
        session.start(source)
        XCTAssertEqual(session.failure, .unavailable)
        XCTAssertNil(session.preparation)

        preview.available = true
        session.start(source)
        session.cancelPreparation()
        await session.preparation?.value
        XCTAssertNil(session.failure)
        XCTAssertFalse(session.busy)

        session.start(source)
        await session.preparation?.value
        XCTAssertEqual(session.failure, .presentation)
        let broken = folder.appending(path: "broken.pdf")
        try Data("damaged".utf8).write(to: broken)
        let link = folder.appending(path: "alias.pdf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        for url in [broken, link, folder, folder.appending(path: "missing.pdf")] {
            session.start(url)
            await session.preparation?.value
            XCTAssertEqual(session.failure, .invalid)
            XCTAssertFalse(session.busy)
        }
        XCTAssertTrue(preview.urls.isEmpty)
    }

    func testLockedPDFRejectedBeforePresentation() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let source = try makePDF(in: folder)
        let locked = folder.appending(path: "locked.pdf")
        let pdf = try XCTUnwrap(PDFDocument(url: source))
        XCTAssertTrue(pdf.write(to: locked, withOptions: [.ownerPasswordOption: "owner", .userPasswordOption: "user"]))
        XCTAssertEqual(PDFDocument(url: locked)?.isLocked, true)
        do {
            _ = try await PrintActionItem.prepare(locked)
            XCTFail("Unexpected print access to locked PDF")
        } catch let failure as PrintActionFailure {
            XCTAssertEqual(failure, .restricted)
        }
    }
}
#endif
