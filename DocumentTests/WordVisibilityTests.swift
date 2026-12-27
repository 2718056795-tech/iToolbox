#if targetEnvironment(simulator)
import PDFKit
import UIKit
import XCTest

@testable import iToolbox

/// A hand-built, synthetic one-page PDF gives independent control over
/// modes that UIGraphicsPDFRenderer normally optimizes away.
final class WordVisibilityTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws { root = try DocumentDisk.job() }
    override func tearDownWithError() throws { if let root { DocumentDisk.clean(root) } }

    private func file(_ name: String, _ commands: String, crop: String = "", form: String = "",
                      prefix: String = "") throws -> URL {
        let resources = "/Font << /F1 4 0 R >>"
        let base = "BT /F1 18 Tf 24 120 Td (VISIBLE) Tj ET\n"
        let page = prefix + base + commands
        func stream(_ content: String, attrs: String = "") -> String {
            "<< \(attrs) /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
        }
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 320 160] \(crop) /Resources << \(resources) /ExtGState << /Off 6 0 R >> /XObject << /Part 7 0 R /Cover 8 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            stream(page),
            "<< /Type /ExtGState /ca 0 /CA 0 >>",
            stream(form, attrs: "/Type /XObject /Subtype /Form /BBox [0 0 320 160] /Resources << \(resources) >>"),
            stream("00>", attrs: "/Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray /Filter /ASCIIHexDecode")
        ]
        var document = "%PDF-1.5\n"
        var xref = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for (i, body) in objects.enumerated() {
            xref += String(format: "%010d 00000 n \n", document.utf8.count)
            document += "\(i + 1) 0 obj\n\(body)\nendobj\n"
        }
        let position = document.utf8.count
        document += "\(xref)trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(position)\n%%EOF\n"
        let url = root.appending(path: name + ".pdf")
        try Data(document.utf8).write(to: url)
        return url
    }

    private func mixed(_ input: URL, keep: String? = nil) throws -> String {
        let product = try WordExport.convert([input], mode: .mixed, into: root, progress: Progress(totalUnitCount: 1))
        let data = try Data(contentsOf: XCTUnwrap(product.files.first))
        if let keep {
            let result = XCTAttachment(data: data, uniformTypeIdentifier: "public.data")
            result.name = "proof--" + keep + ".docx--"
            result.lifetime = .keepAlways
            add(result)
        }
        let xml = try OfficeText.archiveMember(data, name: "word/document.xml")
        return String(decoding: xml, as: UTF8.self)
    }

    func testHiddenTextOverVisibleInkIsNeverRestoredToWord() throws {
        let secret = "BT /F1 18 Tf 3 Tr 24 120 Td (SECRET) Tj ET"
        let normal = try file("normal", "")
        let ordinary = try XCTUnwrap(PDFDocument(url: normal))
        XCTAssertTrue(try PDFTextVisibility.useNativeText(XCTUnwrap(ordinary.page(at: 0))))
        for (name, input) in [
            ("hidden", try file("hidden", secret)),
            ("zero", try file("zero", "q /Off gs BT /F1 18 Tf 24 120 Td (SECRET) Tj ET Q")),
            ("nested", try file("nested", "/Part Do", form: secret))
        ] {
            let doc = try XCTUnwrap(PDFDocument(url: input))
            XCTAssertFalse(try PDFTextVisibility.useNativeText(XCTUnwrap(doc.page(at: 0))), name)
            let xml = try mixed(input, keep: "visibility-" + name)
            XCTAssertFalse(xml.contains("SECRET"))
            XCTAssertTrue(xml.contains("pic:pic"), name)
        }
    }

    func testVisibleOnlyTextAndSearchablePDFNeverCopyAnOldInvisibleLayer() throws {
        let source = try file("invisible", "BT /F1 18 Tf 3 Tr 24 46 Td (SECRET) Tj ET")
        let bytes = try Data(contentsOf: source)
        let stage = try DocumentDisk.directory(root.appending(path: "rebuild"))
        let leaves = try PDFProcessor.inspect(source, name: "invisible")
        let output = try PDFProcessor.export(leaves, as: .searchable, to: stage, progress: Progress(totalUnitCount: 1))
        let file = try XCTUnwrap(output.first)
        let text = try XCTUnwrap(PDFDocument(url: file)?.string)
        XCTAssertFalse(text.contains("SECRET"))
        XCTAssertTrue(text.localizedCaseInsensitiveContains("VISIBLE"))
        let result = XCTAttachment(data: try Data(contentsOf: file), uniformTypeIdentifier: "public.data")
        result.name = "proof--visible-only.pdf--"
        result.lifetime = .keepAlways
        add(result)
        let converted = try PDFProcessor.export(leaves, as: .text, to: stage, progress: Progress(totalUnitCount: 1))
        let words = try String(contentsOf: XCTUnwrap(converted.first), encoding: .utf8)
        XCTAssertFalse(words.contains("SECRET"))
        XCTAssertTrue(words.localizedCaseInsensitiveContains("VISIBLE"))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testWhiteTextOnPaperDoesNotBecomeSearchable() throws {
        for (i, color) in ["1 g", "1 1 1 rg", "0 0 0 0 k", "/DeviceRGB cs 1 1 1 scn"].enumerated() {
            let source = try file("white-ink-\(i)", "\(color) BT /F1 18 Tf 24 48 Td (SECRET) Tj ET")
            let doc = try XCTUnwrap(PDFDocument(url: source))
            XCTAssertFalse(try PDFTextVisibility.mayIndex(XCTUnwrap(doc.page(at: 0))))
            XCTAssertFalse(try mixed(source).contains("SECRET"))
        }
    }

    func testPageFallbackIsOpaqueButVisibleLogoEdgesKeepTransparency() throws {
        let box = CGRect(x: 0, y: 0, width: 3, height: 1)
        let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        func context() throws -> CGContext {
            try XCTUnwrap(CGContext(data: nil, width: 3, height: 1, bitsPerComponent: 8,
                                    bytesPerRow: 12, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format))
        }
        let ctx = try context()
        ctx.clear(box)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 1, y: 0, width: 1, height: 1))
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 0.5)
        ctx.fill(CGRect(x: 2, y: 0, width: 1, height: 1))
        let input = try XCTUnwrap(ctx.makeImage())
        func pixels(_ bytes: Data) throws -> [UInt8] {
            let canvas = try context()
            canvas.clear(box)
            canvas.draw(try XCTUnwrap(UIImage(data: bytes)?.cgImage), in: box)
            let data = try XCTUnwrap(canvas.data)
            return withExtendedLifetime(canvas) { Array(UnsafeRawBufferPointer(start: data, count: 12)) }
        }
        let flat = try pixels(PDFWordImages.png(input))
        XCTAssertEqual([flat[3], flat[7], flat[11]], [255, 255, 255])
        let white = SIMD4<UInt8>(repeating: 255)
        var edited = [white, white, SIMD4<UInt8>(255, 127, 127, 255)]
        let bytes = try edited.withUnsafeMutableBufferPointer {
            try PDFWordImages.crop(input, rect: box, edited: $0)
        }
        let tile = try pixels(bytes)
        XCTAssertEqual(tile[3], tile[7])
        XCTAssertTrue((126...129).contains(Int(tile[11])))
    }

    func testCroppedAndPaintedOverTextCannotReturnAsEditableWords() throws {
        let cropped = try file("edge", "BT /F1 18 Tf 48 56 Td (SHOWSECRET) Tj ET", crop: "/CropBox [0 0 100 160]")
        XCTAssertFalse(try mixed(cropped).contains("SECRET"))
        for (name, gray) in [("black", "0"), ("white", "1")] {
            let commands = "BT /F1 18 Tf 22 56 Td (SHOWSECRET) Tj ET \(gray) g 78 48 126 34 re f"
            let input = try file(name, commands)
            let doc = try XCTUnwrap(PDFDocument(url: input))
            XCTAssertFalse(try PDFTextVisibility.mayIndex(XCTUnwrap(doc.page(at: 0))))
            let xml = try mixed(input, keep: "visibility-" + name)
            XCTAssertFalse(xml.contains("SECRET"), name)
        }
    }

    func testOneCoveredSymbolCannotBeBorrowedFromVisibleNeighbors() throws {
        let amount = "BT /F1 24 Tf 24 56 Td (-917.25) Tj ET"
        let samples: [(String, String)] = [
            ("minus", "\(amount) 1 g 24 50 8 30 re f"),
            ("first", "\(amount) q 13.3 0 0 30 32 50 cm 1 g 0 0 1 1 re f Q"),
            ("digit", "\(amount) 0 g 45 50 m 59 50 l 59 80 l 45 80 l h f"),
            ("period", "\(amount) 1 g 72 50 6.7 30 re f"),
            ("clip", "q 0 0 320 160 re 72 50 6.7 30 re W* n \(amount) Q"),
            ("clip-minus", "q 0 0 320 160 re 24 50 8 30 re W* n \(amount) Q"),
            ("form", "\(amount) q 1 0 0 1 24 50 cm /Part Do Q")
        ]
        for (name, commands) in samples {
            let input = try file("occluded-" + name, commands, form: "1 g 0 0 8 30 re f")
            let source = try XCTUnwrap(PDFDocument(url: input))
            let page = try XCTUnwrap(source.page(at: 0))
            XCTAssertFalse(try PDFTextVisibility.mayIndex(page), name)
            XCTAssertFalse(try PDFTextVisibility.useNativeText(page), name)
            let xml = try mixed(input, keep: "symbol-" + name)
            XCTAssertFalse(xml.contains("917.25"), name)
            XCTAssertTrue(xml.contains("<pic:pic>"), name)
        }
        // Drawing a rule or painting a logo elsewhere does not occlude text.
        let plain = try file("safe", "\(amount) 0 g 8 25 300 1 re f q 25 0 0 25 220 80 cm /Cover Do Q")
        let doc = try XCTUnwrap(PDFDocument(url: plain))
        XCTAssertTrue(try PDFTextVisibility.useNativeText(XCTUnwrap(doc.page(at: 0))))
    }

    func testMixedChecksEachSymbolAcrossFillColorChanges() throws {
        for (name, amount) in [
            ("white-minus", "1 g (-) Tj 0 g (917.25) Tj"),
            ("white-dot", "(-917) Tj 1 1 1 rg [(.)] TJ 0 g (25) Tj"),
            ("white-cmyk", "0 0 0 0 k (-) Tj 0 g (917.25) Tj"),
            ("white-space", "/DeviceRGB cs 1 1 1 scn (-) Tj 0 g (917.25) Tj")
        ] {
            let source = try file(name, "BT /F1 24 Tf 24 56 Td \(amount) ET")
            let pdf = try XCTUnwrap(PDFDocument(url: source))
            let page = try XCTUnwrap(pdf.page(at: 0))
            XCTAssertTrue(page.string?.contains("-917.25") == true, name)
            XCTAssertFalse(try PDFTextVisibility.mayIndex(page), name)
            XCTAssertFalse(try PDFTextVisibility.useNativeText(page), name)
            let keep = ["white-minus", "white-dot"].contains(name) ? "paint-" + name : nil
            let xml = try mixed(source, keep: keep)
            XCTAssertFalse(xml.contains("917"), name)
            XCTAssertTrue(xml.contains("<pic:pic>"), name)
        }

        // Earlier artwork is not proof that the white sign is on dark paper.
        let unrelated = try file("unrelated", "0 g 12 18 280 1 re f BT /F1 24 Tf 24 56 Td 1 g (-) Tj 0 g (917.25) Tj ET")
        XCTAssertFalse(try mixed(unrelated).contains("917.25"))

        let visible = try file("visible-color", "BT /F1 24 Tf 24 56 Td 0 0 1 rg (-) Tj 0 g (917.25) Tj ET")
        XCTAssertTrue(try mixed(visible).contains("-917.25"))
    }

    func testCellShadingAndThinFramesPreserveLaterTextOnly() throws {
        let band = "q 0 0 1 rg 12 73 292 37 re f 1 g BT /F1 18 Tf 24 84 Td (REPORT) Tj ET Q"
        let shade = "q 0.9 g 12 22 292 42 re f Q"
        let contour = "q 0.9 g 12 22 m 304 22 l 304 64 l 12 64 l h f Q"
        let amount = "BT /F1 18 Tf 24 36 Td [(17.) 0 (25)] TJ ET"
        let frame = "q 0.5 w 12 22 292 42 re S 12 68 m 304 68 l S Q"
        let grid = "q 0.3 w 12 22 m 304 22 l 304 64 l 12 64 l h 176 22 m 176 64 l S Q"
        for (name, commands) in [
            ("table", "\(band) \(shade) \(amount) \(frame)"),
            ("grid", "\(band) \(contour) \(amount) \(grid)"),
            ("frame", "\(amount) \(frame)")
        ] {
            let input = try file(name, commands)
            let pdf = try XCTUnwrap(PDFDocument(url: input))
            XCTAssertTrue(try PDFTextVisibility.useNativeText(XCTUnwrap(pdf.page(at: 0))), name)
            let xml = try mixed(input, keep: name == "table" ? "paint-table" : nil)
            XCTAssertTrue(xml.contains("VISIBLE"), name)
            XCTAssertTrue(xml.contains("17.25"), name)
            if name != "frame" { XCTAssertTrue(xml.contains("REPORT"), name) }
        }
        // Identical rectangles painted after their text must still be rejected.
        for (name, commands) in [
            ("overpaint", "\(amount) \(shade)"),
            ("late-contour", "\(amount) \(contour)"),
            ("late-period", "\(shade) \(amount) 0.9 g 44 34 5 8 re f"),
            ("old-title", "1 g 12 110 292 42 re f \(amount)"),
            ("crossing", "\(amount) 1 G 5 w 22 37 m 80 37 l S")
        ] {
            let input = try file(name, commands)
            let pdf = try XCTUnwrap(PDFDocument(url: input))
            XCTAssertFalse(try PDFTextVisibility.useNativeText(XCTUnwrap(pdf.page(at: 0))), name)
            XCTAssertFalse(try mixed(input).contains("17.25"), name)
        }
    }

    func testStrokeClipAndSameColorNeverExposeHiddenWords() throws {
        let body = "BT /F1 20 Tf 24 40 Td (SECRET) Tj ET"
        for (key, prefix, command) in [
            ("stroke", "", "1 G BT /F1 20 Tf 1 Tr 24 40 Td (SECRET) Tj ET"),
            ("clip", "", "q 0 100 320 60 re W n \(body) Q"),
            ("flat", "0 g 12 8 260 76 re f\n", body)
        ] {
            let url = try file(key, command, prefix: prefix)
            let doc = try XCTUnwrap(PDFDocument(url: url))
            let page = try XCTUnwrap(doc.page(at: 0))
            XCTAssertFalse(try PDFTextVisibility.mayIndex(page), key)
            guard case .text(let visible, let recognized) = try PDFPageText.read(page) else {
                return XCTFail("Missing visible text on \(key)")
            }
            XCTAssertTrue(recognized, key)
            XCTAssertFalse(visible.localizedCaseInsensitiveContains("SECRET"), key)
        }
        let normal = try file("normal-clip", "Q", prefix: "q 0 0 320 160 re W n\n")
        let doc = try XCTUnwrap(PDFDocument(url: normal))
        XCTAssertTrue(try PDFTextVisibility.mayIndex(XCTUnwrap(doc.page(at: 0))))
    }

    func testLogoBeforeTextKeepsNativeWordsAndBackgroundScanDoesNot() throws {
        for (size, expected) in [(18, true), (140, false)] {
            let input = try file("backdrop-\(size)", "", prefix: "q 310 0 0 \(size) 0 0 cm /Cover Do Q\n")
            let doc = try XCTUnwrap(PDFDocument(url: input))
            XCTAssertEqual(try PDFTextVisibility.mayIndex(XCTUnwrap(doc.page(at: 0))), expected)
        }
    }

    func testLatePathsAndImagesUseOnlyVisiblePixels() throws {
        let label = "BT /F1 18 Tf 24 46 Td (SECRET) Tj ET "
        let covers = [
            "polygon": "0 g 16 32 m 164 33 l 164 75 l 16 76 l h f",
            "line": "0 G 42 w 16 53 m 164 53 l S",
            "scaled": "q 148 0 0 44 16 32 cm 0 0 1 1 re f Q",
            "image": "q 148 0 0 44 16 32 cm /Cover Do Q"
        ]
        for (name, paint) in covers {
            let source = try file(name, label + paint)
            let doc = try XCTUnwrap(PDFDocument(url: source))
            let page = try XCTUnwrap(doc.page(at: 0))
            XCTAssertFalse(try PDFTextVisibility.mayIndex(page), name)
            guard case .text(let visible, let recognized) = try PDFPageText.read(page) else {
                return XCTFail("Missing visible text on \(name)")
            }
            XCTAssertTrue(recognized, name)
            XCTAssertTrue(visible.localizedCaseInsensitiveContains("VISIBLE"), name)
            XCTAssertFalse(visible.localizedCaseInsensitiveContains("SECRET"), name)
            XCTAssertFalse(try mixed(source).contains("SECRET"), name)
        }
        // An unpainted path does not hide earlier text.
        let plain = try file("outline", "16 32 148 44 re n")
        let clear = try XCTUnwrap(PDFDocument(url: plain))
        XCTAssertTrue(try PDFTextVisibility.mayIndex(XCTUnwrap(clear.page(at: 0))))
    }

    func testCoveredAnnotationStopsAllModesAndRollsBackEarlierFiles() throws {
        let plain = try file("plain", "")
        let doc = try XCTUnwrap(PDFDocument(url: plain))
        let mask = PDFAnnotation(bounds: CGRect(x: 10, y: 108, width: 200, height: 40), forType: .square,
                                 withProperties: nil)
        mask.interiorColor = .black
        try XCTUnwrap(doc.page(at: 0)).addAnnotation(mask)
        let covered = root.appending(path: "covered.pdf")
        XCTAssertTrue(doc.write(to: covered))
        let original = try Data(contentsOf: covered)
        let stage = try DocumentDisk.directory(root.appending(path: "stage"))
        let privacy = stage.appending(path: "uncovered.pdf")
        XCTAssertThrowsError(try PDFPrivacyFile.scrub(covered, removeAnnotations: true, to: privacy))
        XCTAssertFalse(FileManager.default.fileExists(atPath: privacy.path))
        XCTAssertThrowsError(try PDFDiffView.pages(in: covered))
        XCTAssertThrowsError(try PDFPageText.read(XCTUnwrap(PDFDocument(url: covered)?.page(at: 0))))
        XCTAssertThrowsError(try DocumentMarkdown.convert(covered, title: "Protected"))
        let pages = try PDFProcessor.inspect(covered, name: "Covered")
        for mode in [PDFOutput.text, .searchable, .images] {
            XCTAssertThrowsError(try PDFProcessor.export(pages, as: mode, to: stage, progress: Progress(totalUnitCount: 1)))
        }
        for mode in WordMode.allCases {
            XCTAssertThrowsError(try WordExport.convert([plain, covered], mode: mode, into: stage,
                                                        progress: Progress(totalUnitCount: 1))) { error in
                XCTAssertTrue(error is DocumentIssue)
            }
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: stage.path).isEmpty)
        }
        XCTAssertEqual(try Data(contentsOf: covered), original)
    }
}
#endif
