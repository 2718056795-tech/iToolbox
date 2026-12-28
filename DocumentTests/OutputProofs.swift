#if targetEnvironment(simulator)
    import PDFKit
    import UIKit
    import XCTest

    @testable import iToolbox

    /// Keep only files produced from these in-memory fixtures. Another PDF reader,
    /// image decoder and spreadsheet reader can independently inspect the results.
    final class OutputProofs: XCTestCase {
        private var root: URL!
        override func setUpWithError() throws { root = try DocumentDisk.job() }
        override func tearDownWithError() throws { if let root { DocumentDisk.clean(root) } }
        private func stage() throws -> URL {
            try DocumentDisk.directory(root.appending(path: UUID().uuidString))
        }
        private var progress: Progress { Progress(totalUnitCount: 1) }
        private func run(_ step: DocumentStep, _ inputs: [URL]) async throws -> DocumentProduct {
            try await step.run(inputs, in: stage(), progress: progress)
        }
        private func template(_ index: Int, _ inputs: [URL]) async throws -> DocumentProduct {
            let saved = try JSONEncoder().encode(Recipe.examples[index])
            let recipe = try JSONDecoder().decode(Recipe.self, from: saved)
            return try await recipe.run(inputs, folder: stage(), progress: progress)
        }
        private func keep(_ data: Data, _ name: String) {
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.data")
            attachment.name = "proof--" + name + "--"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        private func keep(_ url: URL, _ name: String) throws {
            try DocumentDisk.verify(url)
            keep(try Data(contentsOf: url), name)
        }
        private func png(_ image: UIImage, _ name: String) throws -> URL {
            let url = root.appending(path: name + ".png")
            try XCTUnwrap(image.pngData()).write(to: url)
            return url
        }
        private func cards() throws -> [URL] {
            try ["ALPHA", "BRAVO"].enumerated().map { index, label in
                let image = Imaging.canvas(CGSize(width: 1011, height: 638)) { c in
                    c.setFillColor((index == 0 ? UIColor.red : UIColor.blue).cgColor)
                    c.fill(CGRect(x: 0, y: 0, width: 1011, height: 112))
                    c.fill(CGRect(x: 0, y: 526, width: 1011, height: 112))
                    (("RECEIPT " + label) as NSString).draw(
                        at: CGPoint(x: 68, y: 260),
                        withAttributes: [.font: UIFont.boldSystemFont(ofSize: 88), .foregroundColor: UIColor.black])
                }
                return try png(image, label)
            }
        }
        func testConversionOrderSplitAndMerge() async throws {
            let originals = try cards()
            let bytes = try originals.map { try Data(contentsOf: $0) }
            let value = try await template(0, Array(originals.reversed()))
            XCTAssertFalse(value.missed)
            let saved = try await Repository.shared.publish(
                value.files, name: Recipe.examples[0].steps.last?.text, operation: "workflow")
            XCTAssertEqual(saved.names, ["报名材料.pdf"])
            try keep(XCTUnwrap(saved.files.first), "ordered.pdf")
            try await Repository.shared.remove(saved)
            let split = try await run(.init(tool: .split), value.files)
            XCTAssertEqual(split.files.count, 2)
            let merged = try await template(1, Array(split.files.reversed()))
            try keep(XCTUnwrap(merged.files.first), "merged-mark.pdf")
            for tool in [DocumentTool.jpg, .png, .long, .crop] {
                let output = try await run(.init(tool: tool), value.files)
                XCTAssertEqual(output.files.count, [.jpg, .png].contains(tool) ? 2 : 1)
                for (index, file) in output.files.enumerated() {
                    try keep(file, "\(tool.rawValue)-\(index+1).\(file.pathExtension)")
                }
            }
            let stack = try await run(.init(tool: .watermark, text: "PROOF"), split.files)
            XCTAssertEqual(stack.files.count, 2)
            for (i, file) in stack.files.enumerated() { try keep(file, "marked-\(i+1).pdf") }
            XCTAssertEqual(try originals.map { try Data(contentsOf: $0) }, bytes)
        }
        func testScansAndSignature() async throws {
            let scan = Imaging.canvas(CGSize(width: 800, height: 320)) { c in
                for x in 0..<800 {
                    c.setFillColor(UIColor(white: 0.67 + CGFloat(x) / 3200, alpha: 1).cgColor)
                    c.fill(CGRect(x: x, y: 0, width: 1, height: 320))
                }
                c.setLineWidth(9)
                c.setStrokeColor(UIColor.black.cgColor)
                c.move(to: CGPoint(x: 80, y: 220))
                c.addLine(to: CGPoint(x: 260, y: 80))
                c.addLine(to: CGPoint(x: 380, y: 200))
                c.addLine(to: CGPoint(x: 700, y: 90))
                c.strokePath()
            }
            let file = try png(scan, "scan")
            for style in ScanStyle.allCases {
                let product = try await run(.init(tool: .filter, style: style), [file])
                try keep(XCTUnwrap(product.files.first), "\(style.rawValue).png")
            }
            let ink = try await run(.init(tool: .ink), [file])
            let url = try XCTUnwrap(ink.files.first)
            try keep(url, "ink.png")
            let original = try await run(.init(tool: .compose), cards())
            let sign = DocumentStep(tool: .sign, page: 2, ink: try Data(contentsOf: url))
            let marked = try await run(sign, original.files)
            try keep(XCTUnwrap(original.files.first), "unsigned.pdf")
            try keep(XCTUnwrap(marked.files.first), "signed.pdf")
        }
        func testIDSheet() async throws {
            let inputs = try cards()
            let clean = try await run(.init(tool: .cards), inputs)
            let marked = try await template(4, inputs)
            for (label, product) in [("clean-card", clean), ("card", marked)] {
                XCTAssertEqual(product.files.count, 2)
                for file in product.files { try keep(file, label + "." + file.pathExtension) }
            }
        }
        func testBatchOCRAndSearchable() async throws {
            let photos = try cards()
            let text = try await run(.init(tool: .ocr), photos)
            let url = try XCTUnwrap(text.files.first)
            try keep(url, "batch.txt")
            let lines = try String(contentsOf: url, encoding: .utf8).uppercased()
            let alpha = try XCTUnwrap(lines.range(of: "ALPHA"))
            let bravo = try XCTUnwrap(lines.range(of: "BRAVO"))
            XCTAssertLessThan(alpha.upperBound, bravo.lowerBound)
            let pdf = try await template(2, photos)
            let result = try XCTUnwrap(pdf.files.first)
            try keep(result, "searchable.pdf")
            let doc = try XCTUnwrap(PDFDocument(url: result))
            XCTAssertEqual(doc.pageCount, 2)
            for (index, label) in ["ALPHA", "BRAVO"].enumerated() {
                let page = try XCTUnwrap(doc.page(at: index))
                XCTAssertTrue(page.string?.uppercased().contains(label) == true)
            }
        }
        func testWorkbookKeepsTheLastColumnAndGroupingInThePrintLayout() async throws {
            let summary = ExtractedTable(page: 1, number: 1, estimated: false, rows: [["Entry", "00031"]])
            let detail = ExtractedTable(page: 2, number: 1, estimated: false, rows: [
                ["Section", "Quarterly statement", "Reference", "Unsettled transactions online store", "Total"],
                ["000023", "Refund", "Q4", "Adjusted", "-1,721.25"],
                ["000024", "Goods", "Q4", "Cleared", "$1,234.50"]
            ])
            let tables = [summary, detail]
            let direct = try await TableReader().export(tables, as: .excel, into: stage(), calculateFormattedNumbers: true)
            let flow = try await Composer.workbook(tables, .excel, stage(), calculateFormattedNumbers: true)
            let file = try XCTUnwrap(direct.first)
            let workflow = try XCTUnwrap(flow.files.first)
            let a = try Data(contentsOf: file), b = try Data(contentsOf: workflow)
            for name in ["xl/styles.xml", "xl/worksheets/sheet1.xml", "xl/worksheets/sheet2.xml"] {
                XCTAssertEqual(try OfficeText.archiveMember(a, name: name), try OfficeText.archiveMember(b, name: name))
            }
            try keep(file, "print-layout.xlsx")
        }

        #if DEBUG
        func testVisionTablesAndCorrection() async throws {
            let folder = try stage()
            let pdf = try await TableSample.make(in: folder)
            let raster = try await TableReader().preview(.page(PDFLeaf(file: pdf, name: "table", index: 0), number: 1))
            let photo = try png(UIImage(cgImage: raster), "table")
            let product = try await template(3, [pdf, photo])
            let pages = product.tables.map(\.table)
            XCTAssertEqual(pages.count, 2)
            for (index, table) in pages.enumerated() {
                keep(table.csv(), "raw-\(index+1).csv")
                XCTAssertEqual(
                    table.rows,
                    [
                        ["Item", "Count", "Price"], ["Coffee", "12", "36.50"], ["Tea", "25", "44.00"],
                        ["Milk", "18", "20.50"],
                    ])
            }
            var joined = try XCTUnwrap(ExtractedTable.joined(pages))
            XCTAssertEqual(joined.rows.count, 7)
            guard joined.rows.count == 7, joined.width == 3 else { return XCTFail("Missing cells") }
            joined.correct(.init(row: 4, column: 0), to: "手动核对 0001")
            keep(joined.csv(), "reviewed.csv")
            let reader = TableReader()
            // Match the two keystrokes in the workflow review UI. Reopen a
            // real CSV from the exporter independently of the editing view.
            var edited = try XCTUnwrap(pages.first)
            let cell = ExtractedTable.Position(row: 1, column: 0)
            edited.flagged.insert(cell)
            edited.correct(cell, to: "Coffee9")
            XCTAssertFalse(edited.flagged.contains(cell))
            edited.correct(cell, to: "Coffee99")
            let csv = try await reader.export([edited], as: .csv, into: stage())
            XCTAssertEqual(csv.count, 1)
            let output = try XCTUnwrap(csv.first)
            XCTAssertEqual(try Data(contentsOf: output), edited.csv())
            XCTAssertEqual(pages.first?.rows[1][0], "Coffee")
            try keep(output, "review-entry.csv")
            let excel = try await reader.export([joined], as: .excel, into: stage())
            try keep(XCTUnwrap(excel.first), "reviewed.xlsx")
            let word = try await reader.export([joined], as: .word, into: stage())
            XCTAssertEqual(word.count, 1)
            let result = try XCTUnwrap(word.first)
            let xml = try OfficeText.archiveMember(Data(contentsOf: result), name: "word/document.xml")
            let body = String(decoding: xml, as: UTF8.self)
            XCTAssertTrue(body.contains("<w:tbl>"))
            XCTAssertTrue(body.contains("手动核对 0001"))
            try keep(result, "reviewed.docx")
        }
        #endif
        func testLargeDocumentAndSelection() async throws {
            let source = root.appending(path: "mixed.pdf")
            try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 400, height: 550)).writePDF(to: source) { ctx in
                for i in 1...105 {
                    ctx.beginPage()
                    ("第 \(i) 页 / PAGE-\(i)" as NSString).draw(
                        at: CGPoint(x: 10, y: 40),
                        withAttributes: [.font: UIFont.systemFont(ofSize: 24), .foregroundColor: UIColor.black])
                }
            }
            let data = try Data(contentsOf: source)
            // The full file must survive a size target too small to meet with
            // live text. An output with just one surviving digit is not enough.
            let compressed = try await run(.init(tool: .compress, target: 1), [source])
            XCTAssertTrue(compressed.missed)
            XCTAssertEqual(compressed.misses, 1)
            XCTAssertLessThanOrEqual(compressed.after, data.count)
            try keep(XCTUnwrap(compressed.files.first), "compressed-text.pdf")
            let result = try await run(.init(tool: .pages, range: "1,52,105"), [source])
            var book = try XCTUnwrap(result.book)
            XCTAssertEqual(book.selectedPages.map(\.index), [0, 51, 104])
            let extracted = try PDFProcessor.export(book.selectedPages, as: .combined, to: stage(), progress: progress)
            try keep(XCTUnwrap(extracted.first), "selected.pdf")
            let text = try await run(.init(tool: .extractText), extracted)
            try keep(XCTUnwrap(text.files.first), "mixed.txt")
            // Some system fonts encode 页 as U+2EDA. The usual spelling must
            // find both the selected PDF page and the unmodified TXT.
            let copies = [try XCTUnwrap(extracted.first), try XCTUnwrap(text.files.first)]
            let selectedPDF = try XCTUnwrap(PDFDocument(url: copies[0]))
            let plan = try RedactionPlan(selectedPDF, text: "第 52 页", progress: progress)
            XCTAssertEqual(plan.hits.map(\.count), [1])
            XCTAssertEqual(plan.marks.map(\.isEmpty), [true, false, true])
            for file in copies {
                let entry = LibraryFile(id: .init(batch: UUID(), name: file.lastPathComponent), url: file,
                                        saved: Date(), operation: "测试", labels: LibraryLabels())
                let result = try LibrarySearch.search([entry], query: "第 52 页", scope: .contents)
                let hit = try XCTUnwrap(result.hits.first)
                guard case .body(let excerpt, let index) = hit.match else { return XCTFail("Expected body match") }
                XCTAssertTrue(excerpt.contains("PAGE-52"))
                if file.pathExtension.lowercased() == "pdf" { XCTAssertEqual(index, 2) }
                else { XCTAssertNil(index) }
            }
            try book.select("2-51,53-104")
            book.remove()
            guard book.pages.count == 3 else { return XCTFail("Page deletion") }
            try book.select("2")
            book.rotate()
            book.move(book.pages[2].id, to: book.pages[0].id)
            let output = try PDFProcessor.export(book.pages, as: .combined, to: stage(), progress: progress)
            try keep(XCTUnwrap(output.first), "reordered.pdf")
            XCTAssertEqual(try Data(contentsOf: source), data)
        }
        func testVectorDrawingAndIllustratedPageKeepPathsAtTinyTarget() async throws {
            let source = root.appending(path: "drawing.pdf")
            let paper = CGRect(x: 0, y: 0, width: 420, height: 560)
            let swatch = Imaging.canvas(CGSize(width: 32, height: 32)) { context in
                context.setFillColor(UIColor.blue.cgColor)
                context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
            }
            let bytes = UIGraphicsPDFRenderer(bounds: paper).pdfData { renderer in
                for illustrated in [false, true] {
                    renderer.beginPage()
                    if illustrated { swatch.draw(in: CGRect(x: 46, y: 40, width: 82, height: 82)) }
                    // A stroke plus filled paths are common in forms with
                    // outlined text. Neither page has a selectable character.
                    let c = renderer.cgContext
                    c.setStrokeColor(UIColor.black.cgColor)
                    c.setLineWidth(0.25)
                    c.move(to: CGPoint(x: 30, y: 140))
                    c.addLine(to: CGPoint(x: 390, y: 140))
                    c.strokePath()
                    c.setFillColor(UIColor.red.cgColor)
                    c.fill(CGRect(x: 52, y: 200, width: 75, height: 31))
                }
            }
            try bytes.write(to: source)
            let result = try await run(.init(tool: .compress, target: 1), [source])
            XCTAssertEqual(result.misses, 1)
            let saved = try XCTUnwrap(result.files.first)
            XCTAssertLessThanOrEqual(try saved.bytes(), bytes.count)
            XCTAssertEqual(try Data(contentsOf: source), bytes)
            for file in [source, saved] {
                let document = try XCTUnwrap(PDFDocument(url: file))
                XCTAssertEqual(document.pageCount, 2)
                for i in 0..<2 {
                    let page = try XCTUnwrap(document.page(at: i))
                    XCTAssertEqual(page.numberOfCharacters, 0)
                    XCTAssertFalse(try PDFTextVisibility.permitsRasterCompression(page))
                }
            }
            try keep(source, "vector-source.pdf")
            try keep(saved, "vector-result.pdf")
        }

        func testNontrivialCompression() async throws {
            let width = 1520
            let height = 1120
            var state: UInt32 = 971
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            for i in stride(from: 0, to: pixels.count, by: 4) {
                state = state &* 1_664_525 &+ 1_013_904_223
                pixels[i] = UInt8(truncatingIfNeeded: state >> 24)
                pixels[i + 1] = UInt8(truncatingIfNeeded: state >> 16)
                pixels[i + 2] = UInt8(truncatingIfNeeded: state >> 8)
            }
            let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
            let noise = try XCTUnwrap(
                CGImage(
                    width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                    bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            let raw = Imaging.canvas(CGSize(width: width, height: height)) { c in
                c.draw(noise, in: CGRect(x: 0, y: 0, width: width, height: height))
                c.setFillColor(UIColor.white.cgColor)
                c.fill(CGRect(x: 0, y: 400, width: width, height: 320))
                ("DOCUMENT 000123" as NSString).draw(
                    at: CGPoint(x: 150, y: 490),
                    withAttributes: [.font: UIFont.boldSystemFont(ofSize: 120), .foregroundColor: UIColor.black])
            }
            let input = try png(raw, "noisy")
            let compose = try await run(.init(tool: .compose, paper: .fit, target: 500000), [input])
            let before = try XCTUnwrap(compose.baseline)
            let scan = try XCTUnwrap(PDFDocument(url: before))
            XCTAssertTrue(try PDFTextVisibility.permitsRasterCompression(XCTUnwrap(scan.page(at: 0))))
            try keep(before, "baseline.pdf")
            try keep(XCTUnwrap(compose.files.first), "compose.pdf")
            let shrink = try await run(.init(tool: .compress, target: 500000), [before])
            try keep(XCTUnwrap(shrink.files.first), "compressed.pdf")
            let originalBytes = try Data(contentsOf: before)
            let accepted = try await run(.init(tool: .compress, target: originalBytes.count), [before, before])
            XCTAssertEqual(accepted.files.count, 2)
            XCTAssertEqual(Set(accepted.files).count, 2)
            for copy in accepted.files {
                XCTAssertNotEqual(copy, before)
                XCTAssertEqual(try Data(contentsOf: copy), originalBytes)
            }
            XCTAssertEqual(accepted.before, accepted.after)
            XCTAssertEqual(accepted.misses, 0)
            XCTAssertEqual(try Data(contentsOf: before), originalBytes)
            let privateFolder = try XCTUnwrap(shrink.files.first).deletingLastPathComponent()
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: privateFolder.path).count, 1)
            for result in [compose, shrink] {
                XCTAssertGreaterThan(result.before, 500000)
                XCTAssertEqual(try before.bytes(), result.before)
                XCTAssertEqual(try result.files.first?.bytes(), result.after)
                XCTAssertLessThanOrEqual(result.after, 500000)
                XCTAssertFalse(result.missed)
            }
        }
        func testZIPRenameAndHistory() async throws {
            let originals = try cards()
            let inputs = try await run(.init(tool: .store), originals)
            let zip = try await run(.init(tool: .zip), inputs.files)
            try keep(XCTUnwrap(zip.files.first), "photos.zip")
            let unzipped = try await run(.init(tool: .unzip), zip.files)
            let copies = try await run(.init(tool: .rename), unzipped.files)
            let record = try await Repository.shared.publish(copies.files, name: "报销", operation: "rename")
            let history = try await Repository.shared.records()
            let read = try XCTUnwrap(history.first { $0.id == record.id })
            XCTAssertEqual(read.names, ["报销-001.png", "报销-002.png"])
            for (i, file) in read.files.enumerated() {
                try keep(file, "copy-\(i+1).png")
                XCTAssertEqual(try Data(contentsOf: file), try Data(contentsOf: originals[i]))
            }
            try await Repository.shared.remove(read)
            let updated = try await Repository.shared.records()
            XCTAssertFalse(updated.contains { $0.id == read.id })
        }

        func testSignatureStoreReopenAndRemove() throws {
            let folder = try stage()
            let store = SignatureStore(folder: folder)
            XCTAssertThrowsError(try store.save(Data([1, 2, 3])))
            let sample = try XCTUnwrap(
                Imaging.canvas(CGSize(width: 140, height: 50), opaque: false) { c in
                    c.setStrokeColor(UIColor.black.cgColor)
                    c.move(to: CGPoint(x: 8, y: 40))
                    c.addLine(to: CGPoint(x: 94, y: 10))
                    c.strokePath()
                }.pngData())
            try store.save(sample)
            let reopened = SignatureStore(folder: folder)
            let file = try XCTUnwrap(reopened.list().first)
            XCTAssertEqual(try reopened.read(file), sample)
            try reopened.remove(file)
            XCTAssertTrue(try store.list().isEmpty)
            XCTAssertThrowsError(try reopened.read(file))
        }

        func testWatermarkKeepsTextAndDrawsInk() async throws {
            let input = root.appending(path: "watermark-source.pdf")
            let paper = CGRect(x: 0, y: 0, width: 420, height: 560)
            try UIGraphicsPDFRenderer(bounds: paper).writePDF(to: input) { ctx in
                for marker in ["WATERMARKSOURCE", "SECONDPAGE"] {
                    ctx.beginPage()
                    (marker as NSString).draw(at: CGPoint(x: 36, y: 48), withAttributes: [
                        .font: UIFont.systemFont(ofSize: 22), .foregroundColor: UIColor.black
                    ])
                }
            }
            let before = try Data(contentsOf: input)
            var mark = Mark()
            mark.placement = .tile
            mark.opacity = 0.35
            mark.color = 2
            let export = try await run(.init(tool: .watermark, text: "仅供核对", mark: mark), [input])
            let file = try XCTUnwrap(export.files.first)
            let document = try XCTUnwrap(PDFDocument(url: file))
            XCTAssertEqual(document.pageCount, 2)
            let text = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined()
            XCTAssertTrue(text.contains("WATERMARKSOURCE"))
            XCTAssertTrue(text.contains("SECONDPAGE"))
            let page = try XCTUnwrap(document.page(at: 0))
            let image = page.thumbnail(of: CGSize(width: 210, height: 280), for: .cropBox)
            let ink = redPixels(image)
            let source = try XCTUnwrap(PDFDocument(url: input)?.page(at: 0))
            let unmarked = redPixels(source.thumbnail(of: CGSize(width: 210, height: 280), for: .cropBox))
            XCTAssertGreaterThan(ink, 40, "平铺水印应在页面上留下可见墨迹")
            XCTAssertGreaterThan(ink, unmarked, "水印墨迹应多于未加水印的原页")
            XCTAssertEqual(before, try Data(contentsOf: input))

            mark.placement = .footer
            mark.fontSize = 16
            let footer = try await run(.init(tool: .watermark, text: "页脚标记", mark: mark), [input])
            try keep(file, "mark-tiled.pdf")
            try keep(XCTUnwrap(footer.files.first), "mark-footer.pdf")
            let footerDoc = try XCTUnwrap(PDFDocument(url: try XCTUnwrap(footer.files.first)))
            XCTAssertEqual(footerDoc.pageCount, 2)
            XCTAssertTrue((footerDoc.page(at: 1)?.string ?? "").contains("SECONDPAGE"))
        }

        private func redPixels(_ image: UIImage) -> Int {
            guard let cg = image.cgImage else { return 0 }
            let width = cg.width, height = cg.height
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            var count = 0
            for index in stride(from: 0, to: pixels.count, by: 4) {
                // Opacity 0.35 red over white stays light. A visible mark is
                // still clearly redder than the paper and the black source text.
                let red = Int(pixels[index]), green = Int(pixels[index + 1]), blue = Int(pixels[index + 2])
                if red > 140, red > green + 24, red > blue + 24 { count += 1 }
            }
            return count
        }

        func testPageNumbersKeepTextSkipCoverAndDrawInk() throws {
            let input = root.appending(path: "number-source.pdf")
            let paper = CGRect(x: 0, y: 0, width: 420, height: 560)
            try UIGraphicsPDFRenderer(bounds: paper).writePDF(to: input) { ctx in
                for marker in ["COVERMARK", "SECONDMARK", "THIRDMARK"] {
                    ctx.beginPage()
                    (marker as NSString).draw(at: CGPoint(x: 36, y: 48), withAttributes: [
                        .font: UIFont.systemFont(ofSize: 22), .foregroundColor: UIColor.black
                    ])
                }
            }
            let before = try Data(contentsOf: input)
            var options = PDFPageNumber.Options()
            options.format = .chineseTotal
            options.corner = .bottomRight
            options.skipCover = true
            options.start = 1
            options.fontSize = 12
            options.ink = .dark
            let output = root.appending(path: "numbered.pdf")
            try PDFPageNumberFile.stamp(input, options: options, to: output)
            try keep(output, "numbered.pdf")
            let document = try XCTUnwrap(PDFDocument(url: output))
            XCTAssertEqual(document.pageCount, 3)
            let cover = document.page(at: 0)?.string ?? ""
            let second = document.page(at: 1)?.string ?? ""
            let third = document.page(at: 2)?.string ?? ""
            XCTAssertTrue(cover.contains("COVERMARK"))
            XCTAssertFalse(cover.contains("第 1 页"))
            XCTAssertTrue(second.contains("SECONDMARK"))
            XCTAssertTrue(second.contains("第 1 页"))
            XCTAssertTrue(third.contains("THIRDMARK"))
            XCTAssertTrue(third.contains("第 2 页"))
            let page = try XCTUnwrap(document.page(at: 1))
            let marked = grayPixels(page.thumbnail(of: CGSize(width: 210, height: 280), for: .cropBox))
            let source = try XCTUnwrap(PDFDocument(url: input)?.page(at: 1))
            let unmarked = grayPixels(source.thumbnail(of: CGSize(width: 210, height: 280), for: .cropBox))
            XCTAssertGreaterThan(marked, unmarked, "页码应在编号页留下可见墨迹")
            XCTAssertEqual(before, try Data(contentsOf: input))
        }

        private func grayPixels(_ image: UIImage) -> Int {
            guard let cg = image.cgImage else { return 0 }
            let width = cg.width, height = cg.height
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            var count = 0
            for index in stride(from: 0, to: pixels.count, by: 4) {
                let red = Int(pixels[index]), green = Int(pixels[index + 1]), blue = Int(pixels[index + 2])
                if red < 180, abs(red - green) < 18, abs(green - blue) < 18, red > 40 { count += 1 }
            }
            return count
        }

        func testStampKeepsTextAndMarksOnlyChosenPages() throws {
            let input = root.appending(path: "stamp-source.pdf")
            let paper = CGRect(x: 0, y: 0, width: 420, height: 560)
            try UIGraphicsPDFRenderer(bounds: paper).writePDF(to: input) { ctx in
                for marker in ["FIRSTMARK", "SECONDMARK"] {
                    ctx.beginPage()
                    (marker as NSString).draw(at: CGPoint(x: 36, y: 48), withAttributes: [
                        .font: UIFont.systemFont(ofSize: 22), .foregroundColor: UIColor.black
                    ])
                }
            }
            let before = try Data(contentsOf: input)
            var red = PDFStamp.Options()
            red.text = "已审核"
            red.ink = .red
            red.corner = .bottomRight
            red.scope = .all
            red.angle = -15
            let redOut = root.appending(path: "stamp-red.pdf")
            try PDFStampFile.stamp(input, options: red, to: redOut)
            let redDoc = try XCTUnwrap(PDFDocument(url: redOut))
            XCTAssertEqual(redDoc.pageCount, 2)
            XCTAssertTrue((redDoc.page(at: 0)?.string ?? "").contains("FIRSTMARK"))
            XCTAssertTrue((redDoc.page(at: 1)?.string ?? "").contains("SECONDMARK"))
            XCTAssertTrue((redDoc.page(at: 0)?.string ?? "").contains("已审核"))
            let redPage = try XCTUnwrap(redDoc.page(at: 0))
            let redInk = stampPixels(redPage.thumbnail(of: CGSize(width: 210, height: 280), for: .cropBox), red: true)
            let sourcePage = try XCTUnwrap(PDFDocument(url: input)?.page(at: 0))
            let plain = stampPixels(sourcePage.thumbnail(of: CGSize(width: 210, height: 280), for: .cropBox), red: true)
            XCTAssertGreaterThan(redInk, plain, "红色印章应留下可见墨迹")

            var blue = PDFStamp.Options()
            blue.text = "机密"
            blue.ink = .blue
            blue.corner = .topRight
            blue.scope = .first
            let blueOut = root.appending(path: "stamp-blue.pdf")
            try PDFStampFile.stamp(input, options: blue, to: blueOut)
            try keep(redOut, "stamp-red.pdf")
            try keep(blueOut, "stamp-blue.pdf")
            let blueDoc = try XCTUnwrap(PDFDocument(url: blueOut))
            XCTAssertEqual(blueDoc.pageCount, 2)
            XCTAssertTrue((blueDoc.page(at: 0)?.string ?? "").contains("机密"))
            XCTAssertFalse((blueDoc.page(at: 1)?.string ?? "").contains("机密"))
            let firstBlue = stampPixels(
                try XCTUnwrap(blueDoc.page(at: 0)).thumbnail(of: CGSize(width: 210, height: 280), for: .cropBox),
                red: false)
            let secondBlue = stampPixels(
                try XCTUnwrap(blueDoc.page(at: 1)).thumbnail(of: CGSize(width: 210, height: 280), for: .cropBox),
                red: false)
            let sourceBlue = stampPixels(
                try XCTUnwrap(PDFDocument(url: input)?.page(at: 1)).thumbnail(of: CGSize(width: 210, height: 280), for: .cropBox),
                red: false)
            XCTAssertGreaterThan(firstBlue, 20, "蓝色印章应在首页留下可见墨迹")
            XCTAssertLessThanOrEqual(secondBlue, sourceBlue + 8, "仅首页模式不应在次页留下印章墨迹")
            XCTAssertGreaterThan(firstBlue, secondBlue + 20)
            XCTAssertEqual(before, try Data(contentsOf: input))
        }

        private func stampPixels(_ image: UIImage, red: Bool) -> Int {
            guard let cg = image.cgImage else { return 0 }
            let width = cg.width, height = cg.height
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            var count = 0
            for index in stride(from: 0, to: pixels.count, by: 4) {
                let r = Int(pixels[index]), g = Int(pixels[index + 1]), b = Int(pixels[index + 2])
                if red {
                    if r > 120, r > g + 24, r > b + 24 { count += 1 }
                } else if b > 110, b > r + 20, b > g + 12 {
                    count += 1
                }
            }
            return count
        }

        func testWordGraphicsAndEditableCells() async throws {
            let input = root.appending(path: "graphics.pdf")
            let logo = Imaging.canvas(CGSize(width: 120, height: 60)) { c in
                c.setFillColor(UIColor.red.cgColor)
                c.fill(CGRect(x: 0, y: 0, width: 120, height: 60))
                c.setFillColor(UIColor.yellow.cgColor)
                c.fill(CGRect(x: 12, y: 8, width: 30, height: 24))
            }
            let paper = CGRect(x: 0, y: 0, width: 480, height: 640)
            try UIGraphicsPDFRenderer(bounds: paper).writePDF(to: input) { ctx in
                ctx.beginPage()
                logo.draw(in: CGRect(x: 20, y: 18, width: 80, height: 40))
                let c = ctx.cgContext
                c.setFillColor(UIColor.blue.cgColor)
                c.fill(CGRect(x: 20, y: 80, width: 440, height: 40))
                c.fill(CGRect(x: 20, y: 240, width: 440, height: 2))
                func label(_ value: String, _ x: CGFloat, _ y: CGFloat, _ ink: UIColor = .black) {
                    (value as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                        .font: UIFont.systemFont(ofSize: 14), .foregroundColor: ink
                    ])
                }
                label("REPORT", 32, 90, .white)
                label("Item", 26, 160)
                label("Total", 340, 160)
                label("A001", 26, 200)
                label("17.25", 340, 200)
                ctx.beginPage(withBounds: CGRect(x: 0, y: 0, width: 640, height: 480), pageInfo: [:])
                logo.draw(in: CGRect(x: 80, y: 160, width: 400, height: 200))
            }
            let original = try Data(contentsOf: input)
            keep(original, "graphics.pdf")
            let fixture = try XCTUnwrap(PDFDocument(data: original))
            let firstPage = try XCTUnwrap(fixture.page(at: 0))
            XCTAssertTrue(try PDFTextVisibility.useNativeText(firstPage))
            let content = try XCTUnwrap(PDFWordLines.read(firstPage, points: paper.size))
            // Diagnostic geometry belongs only to this synthetic fixture.
            // Keep the actual Word export below as the acceptance criterion.
            func describe(_ rect: CGRect) -> String {
                "{\(rect.origin.x), \(rect.origin.y), \(rect.size.width), \(rect.size.height)}"
            }
            let boxes = (0..<firstPage.numberOfCharacters).map { describe(firstPage.characterBounds(at: $0)) }
            let lines = content.map { "\($0.text) \(describe($0.rect)) \($0.fontSize)" }
            keep(Data((boxes + lines).joined(separator: "\n").utf8), "graphics-geometry.txt")
            let export = try await run(.init(tool: .word, wordMode: .mixed), [input])
            let file = try XCTUnwrap(export.files.first)
            try keep(file, "mixed.docx")
            let data = try Data(contentsOf: file)
            let xml = String(decoding: try OfficeText.archiveMember(data, name: "word/document.xml"), as: UTF8.self)
            for token in ["<wp:anchor", "<w:tbl>", "REPORT", "A001", "17.25", "landscape"] {
                XCTAssertTrue(xml.contains(token), token)
            }
            XCTAssertEqual(xml.components(separatedBy: "A001").count, 2)
            let rels = try OfficeText.archiveMember(data, name: "word/_rels/document.xml.rels")
            // No count incentive for retaining fragments of editable digits.
            XCTAssertGreaterThanOrEqual(String(decoding: rels, as: UTF8.self).components(separatedBy: ".png").count, 3)
            let portrait = try XCTUnwrap(xml.components(separatedBy: "<w:sectPr>").first)
            for part in portrait.components(separatedBy: "<wp:anchor").dropFirst() {
                let object = try XCTUnwrap(part.components(separatedBy: "</wp:anchor>").first)
                guard object.contains("<pic:pic>") else { continue }
                let offsets = object.components(separatedBy: "<wp:posOffset>")
                guard offsets.count == 3 else { return XCTFail("Missing image position") }
                let top = try XCTUnwrap(Double(String(offsets[2].prefix { $0 != "<" }))) / 12700
                let rawHeight = try XCTUnwrap(object.components(separatedBy: " cy=\"").dropFirst().first)
                let h = try XCTUnwrap(Double(String(rawHeight.prefix { $0 != "\"" }))) / 12700
                XCTAssertFalse(top < 225 && top + h > 150, "Bitmap on editable text")
            }
            XCTAssertEqual(original, try Data(contentsOf: input))
        }

        func testWordTextAndImages() async throws {
            let input = root.appending(path: "source.pdf")
            let rect = CGRect(x: 0, y: 0, width: 410, height: 605)
            try UIGraphicsPDFRenderer(bounds: rect).writePDF(to: input) { ctx in
                for (i, token) in ["中英 Invoice 000123 <&>", "請求書 / END 2026"].enumerated() {
                    ctx.beginPage(
                        withBounds: i == 0 ? rect : CGRect(x: 0, y: 0, width: 605, height: 410), pageInfo: [:])
                    (token as NSString).draw(
                        at: CGPoint(x: 30, y: 110),
                        withAttributes: [
                            .font: UIFont.systemFont(ofSize: 24), .foregroundColor: UIColor.black,
                        ])
                }
            }
            let initial = try Data(contentsOf: input)
            let export = try await run(.init(tool: .word), [input, input])
            XCTAssertEqual(export.files.map(\.lastPathComponent), ["source.docx", "source (2).docx"])
            let first = try XCTUnwrap(export.files.first)
            try keep(first, "editable.docx")
            let xml = try OfficeText.archiveMember(Data(contentsOf: first), name: "word/document.xml")
            let content = String(decoding: xml, as: UTF8.self)
            XCTAssertTrue(content.contains("000123") && content.contains("END"))
            let images = try await run(.init(tool: .word, wordMode: .layout), [input])
            try keep(XCTUnwrap(images.files.first), "layout.docx")
            XCTAssertEqual(initial, try Data(contentsOf: input))
        }

        func testWordScanBothModes() async throws {
            let inputs = try cards()
            let scan = try await run(.init(tool: .compose, paper: .fit), inputs)
            let auto = try await run(.init(tool: .word), scan.files)
            let photos = try await template(5, inputs)
            for (name, product) in [("scan", auto), ("photos", photos)] {
                let file = try XCTUnwrap(product.files.first)
                try keep(file, name + ".docx")
                let xml = try OfficeText.archiveMember(Data(contentsOf: file), name: "word/document.xml")
                let text = String(decoding: xml, as: UTF8.self).uppercased()
                XCTAssertTrue(text.contains("ALPHA") && text.contains("BRAVO"))
            }
        }

        func testImporterAfterProviderDropsTemporaryFile() async throws {
            let inputs = try cards()
            let values = try inputs.map { try Data(contentsOf: $0) }
            let items = ImportItem.documents(inputs, format: .images)
            for file in inputs { try FileManager.default.removeItem(at: file) }
            let output = try await DocumentSession.stage(items, in: stage(), progress: progress)
            XCTAssertEqual(output.map(\.lastPathComponent), inputs.map(\.lastPathComponent))
            XCTAssertEqual(try output.map { try Data(contentsOf: $0) }, values)
        }
    }
#endif
