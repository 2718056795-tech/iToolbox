import CoreImage
import PDFKit
import UIKit
import XCTest

@testable import iToolbox

final class BarcodeReaderTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws { root = try DocumentDisk.job() }
    override func tearDownWithError() throws { if let root { DocumentDisk.clean(root) } }

    private func mark(_ text: String, qr: Bool) throws -> UIImage {
        let filter = try XCTUnwrap(CIFilter(name: qr ? "CIQRCodeGenerator" : "CICode128BarcodeGenerator"))
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        if !qr { filter.setValue(70, forKey: "inputBarcodeHeight") }
        let raw = try XCTUnwrap(filter.outputImage)
        let raster = try XCTUnwrap(CIContext(options: [.useSoftwareRenderer: true]).createCGImage(raw, from: raw.extent))
        let factor: CGFloat = qr ? 16 : 4
        let body = CGSize(width: CGFloat(raster.width) * factor, height: CGFloat(raster.height) * factor)
        return Imaging.canvas(CGSize(width: body.width + 192, height: body.height + 192)) { graphics in
            graphics.interpolationQuality = .none
            UIImage(cgImage: raster).draw(in: CGRect(origin: CGPoint(x: 96, y: 96), size: body))
        }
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
        for inputs in [[blank], [bad], Array(repeating: blank, count: BarcodeReport.maxSheets + 1)] {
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
