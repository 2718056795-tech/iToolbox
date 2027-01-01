import AVFoundation
import CoreImage
import PDFKit
import UIKit
import Vision
import VisionKit
import XCTest

@testable import iToolbox

final class BarcodeReaderTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws { root = try DocumentDisk.job() }
    override func tearDownWithError() throws { if let root { DocumentDisk.clean(root) } }

    @MainActor func testCameraPreflightSkipsUnsafeProbesAndDistinguishesRecoveryPaths() {
        func unexpectedProbe() -> Bool { XCTFail("Unexpected camera capability probe"); return false }
        func unexpectedAuthorization() -> AVAuthorizationStatus { XCTFail("Unexpected authorization check"); return .denied }
        XCTAssertEqual(LiveBarcodeCamera.resolve(hasPurpose: false, supported: unexpectedProbe(),
                                                  authorization: unexpectedAuthorization(), available: unexpectedProbe()),
                       .blocked(.missingPurpose))
        XCTAssertEqual(LiveBarcodeCamera.resolve(hasPurpose: true, supported: false,
                                                  authorization: unexpectedAuthorization(), available: unexpectedProbe()),
                       .blocked(.unsupported))
        let outcomes: [(AVAuthorizationStatus, BarcodeCameraSession.Access)] = [
            (.notDetermined, .needsPermission), (.restricted, .blocked(.restricted)), (.denied, .blocked(.denied))
        ]
        for (status, expected) in outcomes {
            XCTAssertEqual(LiveBarcodeCamera.resolve(hasPurpose: true, supported: true,
                                                      authorization: status, available: unexpectedProbe()), expected)
        }
        for available in [true, false] {
            XCTAssertEqual(LiveBarcodeCamera.resolve(hasPurpose: true, supported: true,
                                                      authorization: .authorized, available: available),
                           available ? .ready : .blocked(.unavailable))
        }
    }

    @MainActor func testScannerInterruptionPrefersCurrentPermissionAndOtherwiseUsesVisionKitReason() {
        XCTAssertEqual(LiveBarcodeCamera.failure(.cameraRestricted, access: .blocked(.denied)), .denied)
        XCTAssertEqual(LiveBarcodeCamera.failure(.cameraRestricted, access: .blocked(.restricted)), .restricted)
        XCTAssertEqual(LiveBarcodeCamera.failure(.cameraRestricted, access: .blocked(.unavailable)), .unavailable)
        XCTAssertEqual(LiveBarcodeCamera.failure(.cameraRestricted, access: .ready), .unavailable)
        XCTAssertEqual(LiveBarcodeCamera.failure(.unsupported, access: .ready), .unsupported)
        XCTAssertEqual(LiveBarcodeCamera.failure(nil, access: .needsPermission), .noDecision)
        XCTAssertEqual(LiveBarcodeCamera.failure(nil, access: .blocked(.missingPurpose)), .missingPurpose)
        XCTAssertEqual(LiveBarcodeCamera.failure(nil, access: .ready), .unavailable)
    }

    private func mark(_ text: String, qr: Bool, border: CGFloat = 96) throws -> UIImage {
        let filter = try XCTUnwrap(CIFilter(name: qr ? "CIQRCodeGenerator" : "CICode128BarcodeGenerator"))
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        if !qr { filter.setValue(70, forKey: "inputBarcodeHeight") }
        let raw = try XCTUnwrap(filter.outputImage)
        let raster = try XCTUnwrap(CIContext(options: [.useSoftwareRenderer: true]).createCGImage(raw, from: raw.extent))
        let factor: CGFloat = qr ? 16 : 4
        let body = CGSize(width: CGFloat(raster.width) * factor, height: CGFloat(raster.height) * factor)
        return Imaging.canvas(CGSize(width: body.width + 2 * border, height: body.height + 2 * border)) { graphics in
            graphics.interpolationQuality = .none
            UIImage(cgImage: raster).draw(in: CGRect(origin: CGPoint(x: border, y: border), size: body))
        }
    }

    func testCameraOutputUsesProtectedTextWorkflowAndPreservesPayload() async throws {
        let qr = try XCTUnwrap(BarcodeReport.Code(format: BarcodeReader.name(.qr),
                                                 text: "https://example.invalid/a?item=0012", data: nil))
        let label = try XCTUnwrap(BarcodeReport.Code(format: BarcodeReader.name(.code128),
                                                    text: "000025631", data: nil))
        let binary = try XCTUnwrap(BarcodeReport.Code(format: BarcodeReader.name(.dataMatrix),
                                                     text: nil, data: Data([0, 255, 1])))
        var urls = Set<URL>()
        for code in [qr, label, binary] {
            let progress = Progress(totalUnitCount: 1)
            let result = try await BarcodeReader.cameraResult(code, in: root, progress: progress)
            let report = try XCTUnwrap(result.barcodes)
            XCTAssertEqual(report.count, 1)
            XCTAssertEqual(report.sheets.first?.codes, [code])
            XCTAssertTrue(progress.isFinished)
            XCTAssertEqual(result.files.count, 1)
            let output = try XCTUnwrap(result.files.first)
            XCTAssertTrue(urls.insert(output).inserted)
            XCTAssertEqual(output.pathExtension, "txt")
            XCTAssertEqual(try String(contentsOf: output, encoding: .utf8),
                           "[1] " + tr("相机", "Camera") + "\n" + code.label + "\n" + code.payload + "\n")
        }
        XCTAssertEqual(label.format, "Code 128")
        XCTAssertEqual(binary.payload, "AP8B")
        let cancelled = Progress(totalUnitCount: 1)
        cancelled.cancel()
        do {
            _ = try await BarcodeReader.cameraResult(qr, in: root, progress: cancelled)
            XCTFail("A cancelled scan produced a document")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 3)
    }

    func testFailedVisionUsesRealQRAndCode128PixelsInReadingOrder() throws {
        let qr = try mark("QR-local-917", qr: true)
        let line = try mark("BOX-001234567890", qr: false)
        let size = CGSize(width: max(qr.size.width, line.size.width), height: qr.size.height + line.size.height * 2)
        let sheet = Imaging.canvas(size) { context in
            context.interpolationQuality = .none
            qr.draw(at: .zero)
            line.draw(at: CGPoint(x: 0, y: qr.size.height))
            line.draw(at: CGPoint(x: 0, y: qr.size.height + line.size.height))
        }
        let result = try BarcodeReader.detect(XCTUnwrap(sheet.cgImage), progress: Progress(totalUnitCount: 1)) { _, _ in
            throw DocumentIssue.invalid
        }
        XCTAssertTrue(result.requestFailed)
        XCTAssertTrue(result.usedFallback)
        XCTAssertEqual(result.codes.map(\.format), ["QR", "Code 128", "Code 128"])
        XCTAssertEqual(result.codes.map(\.payload), ["QR-local-917", "BOX-001234567890", "BOX-001234567890"])
        XCTAssertEqual(result.unreadable, 0)
    }

    func testEmptyVisionRetriesPixelsAndDistinguishesFailedRequestsFromBlank() throws {
        let progress = Progress(totalUnitCount: 1)
        let qr = try XCTUnwrap(mark("QR-EMPTY-012", qr: true, border: 80).cgImage)
        let recovered = try BarcodeReader.detect(qr, progress: progress) { _, _ in [] }
        XCTAssertTrue(recovered.usedFallback)
        XCTAssertFalse(recovered.requestFailed)
        XCTAssertEqual(recovered.codes.map(\.payload), ["QR-EMPTY-012"])

        let blank = try XCTUnwrap(Imaging.canvas(CGSize(width: 320, height: 240)) { _ in }.cgImage)
        let empty = try BarcodeReader.detect(blank, progress: progress) { _, _ in [] }
        XCTAssertTrue(empty.codes.isEmpty)
        XCTAssertFalse(empty.requestFailed)
        XCTAssertEqual(empty.unreadable, 0)
        var calls = 0
        let failed = try BarcodeReader.detect(blank, progress: progress) { _, _ in
            calls += 1
            if calls == 1 { throw DocumentIssue.invalid }
            return []
        }
        XCTAssertTrue(failed.codes.isEmpty)
        XCTAssertTrue(failed.requestFailed)
        XCTAssertFalse(failed.usedFallback)
        XCTAssertThrowsError(try BarcodeReader.detect(qr, progress: progress) { _, _ in
            throw CancellationError()
        }) { XCTAssertTrue($0 is CancellationError) }
    }

    func testPickerSizedQRAndCode128ReadFromPNGFiles() throws {
        // Match the picker fixture's quiet zone. Supply just pixels to the
        // reader and require the actual payload, format and sheet order.
        let qr = root.appending(path: "first.png")
        let line = root.appending(path: "second.png")
        try XCTUnwrap(mark("ITB-QR-00042", qr: true, border: 80).pngData()).write(to: qr)
        try XCTUnwrap(mark("BOX-30751", qr: false).pngData()).write(to: line)
        let result = try BarcodeReader.run([qr, line], in: root, progress: Progress(totalUnitCount: 1))
        let report = try XCTUnwrap(result.barcodes)
        XCTAssertEqual(report.sheets.map(\.source), ["first.png", "second.png"])
        XCTAssertEqual(report.sheets.map { $0.codes.map(\.payload) }, [["ITB-QR-00042"], ["BOX-30751"]])
        XCTAssertEqual(report.sheets.map { $0.codes.map(\.format) }, [["QR"], ["Code 128"]])
        XCTAssertEqual(report.sheets.map(\.unreadable), [0, 0])
    }

    func testLeadingZerosFromCode128PixelsAndPDFQRCodeSurviveTextExport() throws {
        let value = "0000256310"
        let label = try mark(value, qr: false)
        let qr = try mark(value, qr: true)
        let progress = Progress(totalUnitCount: 1)
        let fallback = try BarcodeReader.detect(XCTUnwrap(label.cgImage), progress: progress) { _, _ in [] }
        XCTAssertTrue(fallback.usedFallback)
        XCTAssertEqual(fallback.codes.map(\.payload), [value])

        let image = root.appending(path: "digits.png")
        try XCTUnwrap(label.pngData()).write(to: image)
        let pdf = root.appending(path: "digits.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: qr.size)).writePDF(to: pdf) { renderer in
            renderer.beginPage()
            qr.draw(at: .zero)
        }
        let result = try BarcodeReader.run([image, pdf], in: root, progress: progress)
        let report = try XCTUnwrap(result.barcodes)
        XCTAssertEqual(report.sheets.map { $0.codes.map(\.payload) }, [[value], [value]])
        XCTAssertEqual(report.sheets.flatMap(\.codes).map(\.format), ["Code 128", "QR"])
        let saved = try String(contentsOf: XCTUnwrap(result.files.first), encoding: .utf8)
        XCTAssertEqual(saved.components(separatedBy: "\n").filter { $0 == value }.count, 2)
    }

    func testRepeatedCode128ScanlinesStayDistinctAcrossPhysicalLabels() throws {
        let label = try mark("BOX-30751", qr: false)
        let size = label.size
        let sheet = Imaging.canvas(CGSize(width: size.width, height: 2 * size.height)) { context in
            context.interpolationQuality = .none
            label.draw(at: .zero)
            label.draw(at: CGPoint(x: 0, y: size.height))
        }
        let code = try XCTUnwrap(BarcodeReport.Code(format: "Code 128", text: "BOX-30751", data: nil))
        func scans(_ count: Int, top: CGFloat) -> [BarcodeReport.Reading] {
            (0..<count).map { i in
                let y = top + 96 + (CGFloat(i) + 0.5) * (size.height - 192) / CGFloat(count)
                let bounds = CGRect(x: 96, y: y, width: size.width - 192, height: 1)
                return BarcodeReport.Reading(code: code, bounds: bounds)
            }
        }
        // Reproduce both CI multiplicities even when the current Vision
        // revision emits just one full-height box or falls back to pixels.
        let first = scans(15, top: 0)
        let both = first + scans(5, top: size.height)
        let progress = Progress(totalUnitCount: 1)
        XCTAssertEqual(try BarcodeReader.physicalCodes(first, in: XCTUnwrap(label.cgImage), progress: progress), [code])
        let raster = try XCTUnwrap(sheet.cgImage)
        XCTAssertEqual(try BarcodeReader.physicalCodes(both, in: raster, progress: progress), [code, code])
        progress.cancel()
        XCTAssertThrowsError(try BarcodeReader.physicalCodes(both, in: raster, progress: progress)) {
            XCTAssertTrue($0 is CancellationError)
        }

        let file = root.appending(path: "two-labels.png")
        try XCTUnwrap(sheet.pngData()).write(to: file)
        let result = try BarcodeReader.run([file], in: root, progress: Progress(totalUnitCount: 1))
        let report = try XCTUnwrap(result.barcodes)
        XCTAssertEqual(report.sheets.map(\.codes), [[code, code]])
        XCTAssertEqual(report.sheets.map(\.unreadable), [0])
        let saved = try String(contentsOf: XCTUnwrap(result.files.first), encoding: .utf8)
        XCTAssertEqual(saved.components(separatedBy: "\n").filter { $0 == code.payload }.count, 2)
    }

    func testQRAndLinearBarcodeInImageAndMultipagePDF() async throws {
        let qr = try mark("ITB-QR-00042", qr: true)
        let line = try mark("ITB-128-0017", qr: false)
        let original = try XCTUnwrap(qr.pngData())
        let image = root.appending(path: "label.png")
        try original.write(to: image)
        let file = root.appending(path: "pages.pdf")
        let bounds = CGRect(x: 0, y: 0, width: 600, height: 800)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: file) { renderer in
            renderer.beginPage()
            renderer.beginPage()
            let height = line.size.height * 500 / line.size.width
            line.draw(in: CGRect(x: 50, y: 200, width: 500, height: height))
            renderer.beginPage()
            qr.draw(in: CGRect(x: 80, y: 180, width: 440, height: 440))
        }
        let source = try Data(contentsOf: file)
        let progress = Progress(totalUnitCount: 1)
        let input = [image, file]
        let recipe = Recipe(name: "Read", steps: [.init(tool: .barcodes)])
        let product = try await recipe.run(input, folder: root, progress: progress)
        let report = try XCTUnwrap(product.barcodes)
        XCTAssertEqual(report.sheets.count, 4)
        XCTAssertEqual(report.sheets.map(\.page), [nil, 1, 2, 3])
        XCTAssertEqual(report.sheets.map { $0.codes.map(\.payload) },
                       [["ITB-QR-00042"], [], ["ITB-128-0017"], ["ITB-QR-00042"]])
        XCTAssertEqual(report.sheets.flatMap(\.codes).map(\.format), ["QR", "Code 128", "QR"])
        XCTAssertEqual(report.sheets.map(\.unreadable), [0, 0, 0, 0])
        XCTAssertEqual(progress.fractionCompleted, 1)
        XCTAssertEqual(try Data(contentsOf: file), source)
        XCTAssertEqual(try Data(contentsOf: image), original)
        let url = try XCTUnwrap(product.files.first)
        XCTAssertEqual(url.pathExtension, "txt")
        let data = try Data(contentsOf: url)
        let words = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(words.contains("pages.pdf · 2"))
        XCTAssertTrue(words.contains("ITB-128-0017"))
        let record = try await Repository.shared.publish([url], name: "Labels", operation: "barcodes")
        let saved = try Data(contentsOf: XCTUnwrap(record.files.first))
        try await Repository.shared.remove(record)
        XCTAssertEqual(saved, data)
        let proof = XCTAttachment(data: saved, uniformTypeIdentifier: "public.data")
        proof.name = "proof--barcodes.txt--"
        proof.lifetime = .keepAlways
        add(proof)
    }

    func testNoCodesDamagedImageAndCancellationDoNotCreateOutputs() async throws {
        let blank = root.appending(path: "blank.png")
        try XCTUnwrap(Imaging.canvas(CGSize(width: 320, height: 240)) { _ in }.pngData()).write(to: blank)
        let bad = root.appending(path: "bad.png")
        try Data("damaged".utf8).write(to: bad)
        let out = try DocumentDisk.directory(root.appending(path: "outputs"))
        let step = DocumentStep(tool: .barcodes)
        do {
            _ = try await step.run([blank], in: out, progress: Progress(totalUnitCount: 1))
            XCTFail("A blank image produced a report")
        } catch let issue as DocumentIssue {
            XCTAssertTrue(issue.localizedDescription.contains(tr("未读到二维码或条码", "No readable codes")))
        }
        for inputs in [[bad], Array(repeating: blank, count: BarcodeReport.maxSheets + 1)] {
            do {
                _ = try await step.run(inputs, in: out, progress: Progress(totalUnitCount: 1))
                XCTFail("Unexpected success")
            } catch {
                XCTAssertFalse(error is CancellationError)
            }
        }
        let cancel = Progress(totalUnitCount: 1)
        cancel.cancel()
        do {
            _ = try await step.run([blank], in: out, progress: cancel)
            XCTFail("Cancelled operation completed")
        } catch is CancellationError {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: out.path).isEmpty)
    }
}
