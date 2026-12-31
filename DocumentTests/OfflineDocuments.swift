import PDFKit
import UIKit
import XCTest

@testable import iToolbox

/// Exercises the production workflow nodes using only local data generated during each test.
final class OfflineDocuments: XCTestCase {
    private var folder: URL!
    override func setUpWithError() throws { folder = try DocumentDisk.job() }
    override func tearDownWithError() throws {
        if let folder { DocumentDisk.clean(folder) }
    }
    private func stage() throws -> URL {
        try DocumentDisk.directory(folder.appendingPathComponent(UUID().uuidString))
    }
    private func image(_ name: String, width: Int = 860, height: Int = 510) throws -> URL {
        let url = folder.appending(path: name + ".png")
        let size = CGSize(width: width, height: height)
        let sample = Imaging.canvas(size, opaque: false) { c in
            c.setFillColor(UIColor.white.cgColor)
            c.fill(CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8))
            ("报销确认 / RECEIPT 00123" as NSString).draw(
                at: CGPoint(x: 38, y: 110),
                withAttributes: [.font: UIFont.systemFont(ofSize: 36), .foregroundColor: UIColor.black])
            c.setFillColor(UIColor.black.cgColor)
            c.fill(CGRect(x: 40, y: 205, width: 120, height: 12))
        }
        try XCTUnwrap(sample.pngData()).write(to: url)
        return url
    }
    private func run(_ tool: DocumentTool, _ files: [URL], text: String = "") async throws -> DocumentProduct {
        try await DocumentStep(tool: tool, text: text).run(files, in: stage(), progress: Progress(totalUnitCount: 1))
    }
    @MainActor func testFilesRoutesAndLegacyPins() {
        let files = Tool.files
        let utilities = Tool.utilities
        let all = Tool.allEntries
        XCTAssertEqual(Set(files).count, files.count)
        XCTAssertEqual(Set(utilities).count, utilities.count)
        XCTAssertTrue(Set(files).isDisjoint(with: Set(utilities)))
        XCTAssertEqual(all.filter { $0.matches("合并 PDF") }, [.pdf])
        XCTAssertEqual(all.filter { $0.matches("PDF 转 JPG") }, [.pdf])
        XCTAssertEqual(all.filter { $0.matches("图片转PDF") }, [.pdf])
        XCTAssertEqual(all.filter { $0.matches("表格转 Excel") }, [.table])
        XCTAssertEqual(all.filter { $0.matches("表格转 Word") }, [.table])
        XCTAssertEqual(all.filter { $0.matches("图片识字") }, [.imageText])
        for action in DocumentTool.allCases {
            XCTAssertEqual(all.filter { $0 == Tool.owner(of: action) }.count, 1)
        }
        XCTAssertEqual(Tool.favorites("compose,png,jpg,long,ocr,merge,split,crop,zip,unzip"),
                       [.pdf, .imageText, .copyZip, .copyUnzip])
        XCTAssertEqual(Tool.favorites("unzip,copyUnzip,rename,store,zip,copyZip,copies"),
                       [.copyUnzip, .copies, .copyZip])
        XCTAssertEqual(Tool.favorites("compress,pdfCompress,compression,compress"),
                       [.pdf, .pdfCompress, .compression])
        XCTAssertEqual(Tool.favorites("fromPDF,pdf,toPDF,png,word,notes"), [.pdf, .notes])
        for key in ["PDF 转图片", "多图转 PDF", "PDF 转长图", "PDF 转 Word", "PDF 转 TXT", "压缩 PDF", "页面排序",
                    "图文混排", "DOCX", "页码", "编号", "page number",
                    "印章", "盖章", "签章", "stamp"] {
            XCTAssertEqual(all.filter { $0.matches(key) }, [.pdf], key)
        }
        XCTAssertEqual(all.filter { $0.matches("文档识字") }, [.notes])
        XCTAssertEqual(all.filter { $0.matches("PDF 转 Excel") }, [.table])
        let steps = DocumentTool.stepGroups.flatMap { $0.tools }
        XCTAssertEqual(Set(steps).count, steps.count)
        XCTAssertEqual(Set(steps), Set(DocumentTool.allCases).subtracting([.sign, .store]))
    }

    func testOrderBudgetAndOriginal() async throws {
        let a = try image("a")
        let b = try image("b", width: 510, height: 860)
        let original = try Data(contentsOf: a)
        let action = DocumentStep(tool: .compose, paper: .fit, target: 100000)
        let value = try await action.run([b, a], in: stage(), progress: Progress(totalUnitCount: 1))
        let pdf = try XCTUnwrap(PDFDocument(url: value.files[0]))
        XCTAssertEqual(pdf.pageCount, 2)
        XCTAssertLessThan(try XCTUnwrap(pdf.page(at: 0)).bounds(for: .mediaBox).width, 842)
        XCTAssertEqual(try XCTUnwrap(pdf.page(at: 1)).bounds(for: .mediaBox).width, 842, accuracy: 1)
        XCTAssertEqual(value.after, try value.files[0].bytes())
        XCTAssertLessThanOrEqual(value.after, value.before)
        XCTAssertEqual(value.missed, value.after > 100000)
        let tiny = try Imaging.compose(
            [a], paper: .letter, horizontal: true, target: 1, folder: stage(), progress: Progress(totalUnitCount: 1))
        XCTAssertTrue(tiny.missed)
        XCTAssertEqual(try Data(contentsOf: a), original)
    }
    func testBatchFailureAndPrecancelledJobLeaveNoFirstFile() async throws {
        let original = try await run(.compose, [image("scan")]).files[0]
        let bytes = try Data(contentsOf: original)
        let damaged = folder.appending(path: "broken.pdf")
        try Data("invalid".utf8).write(to: damaged)
        for tool in [DocumentTool.compress, .split] {
            for cancel in [false, true] {
                let destination = try stage()
                let old = destination.appending(path: "Output-1.pdf")
                try bytes.write(to: old)
                let progress = Progress(totalUnitCount: 1)
                if cancel { progress.cancel() }
                do {
                    _ = try await DocumentStep(tool: tool, target: bytes.count)
                        .run([original, damaged], in: destination, progress: progress)
                    XCTFail("Incomplete batch was accepted")
                } catch {
                    XCTAssertEqual(error is CancellationError, cancel)
                }
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: destination.path), ["Output-1.pdf"])
                XCTAssertEqual(try Data(contentsOf: old), bytes)
                XCTAssertEqual(try Data(contentsOf: original), bytes)
            }
        }
    }

    func testPDFConversionsAndVisualMarks() async throws {
        let pdf = try await run(.compose, [image("p1"), image("p2")])
        let original = try Data(contentsOf: pdf.files[0])
        for tool in [DocumentTool.long, .crop, .watermark, .split, .jpg, .png, .compress] {
            let value = try await run(tool, pdf.files, text: "仅供测试")
            XCTAssertEqual(value.files.count, [.split, .jpg, .png].contains(tool) ? 2 : 1)
            for url in value.files { try DocumentDisk.verify(url) }
        }
        let mark = try image("sig")
        let step = DocumentStep(tool: .sign, ink: try Data(contentsOf: mark))
        let signed = try await step.run(pdf.files, in: stage(), progress: Progress(totalUnitCount: 1))
        try DocumentDisk.verify(signed.files[0], pages: 2)
        XCTAssertEqual(try Data(contentsOf: pdf.files[0]), original)
    }
    func testIndependentCropAcrossTwoPDFsAndStoredRecipe() async throws {
        let first = try await run(.compose, [image("left")])
        let second = try await run(.compose, [image("right")])
        var crop = DocumentCrop(all: 0)
        crop.left = 0.25
        crop.top = 0.10
        let recipe = Recipe(name: "去掉页眉和左边栏", steps: [DocumentStep(tool: .crop, crop: crop)])
        let stored = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(recipe))
        let originals = first.files + second.files
        let result = try await stored.run(originals, folder: stage(), progress: Progress(totalUnitCount: 1))
        XCTAssertEqual(result.files.count, 2)
        for file in result.files {
            let pdf = try XCTUnwrap(PDFDocument(url: file))
            let page = try XCTUnwrap(pdf.page(at: 0))
            let rect = page.bounds(for: .cropBox)
            let box = page.bounds(for: .mediaBox)
            XCTAssertEqual(rect.width, box.width * 0.75, accuracy: 1)
            XCTAssertEqual(rect.minX, box.minX + box.width * 0.25, accuracy: 1)
            XCTAssertEqual(rect.height, box.height * 0.9, accuracy: 1)
        }
        for source in originals {
            let page = try XCTUnwrap(PDFDocument(url: source)?.page(at: 0))
            XCTAssertEqual(page.bounds(for: .cropBox), page.bounds(for: .mediaBox))
        }
    }
    func testFiltersIDAndTransparency() async throws {
        let samples = try [image("front"), image("back")]
        for style in ScanStyle.allCases {
            let step = DocumentStep(tool: .filter, style: style)
            let value = try await step.run(samples, in: stage(), progress: Progress(totalUnitCount: 2))
            XCTAssertEqual(value.files.count, 2)
            for url in value.files { try DocumentDisk.verify(url) }
        }
        let ink = try await run(.ink, samples)
        let cg = try XCTUnwrap(Imaging.decode(ink.files[0], edge: 860).cgImage)
        XCTAssertTrue([CGImageAlphaInfo.first, .last, .premultipliedFirst, .premultipliedLast].contains(cg.alphaInfo))
        let cards = try await run(.cards, samples, text: "本人核对")
        try DocumentDisk.verify(cards.files[0], pages: 1)
        try DocumentDisk.verify(cards.files[1])
        XCTAssertEqual(
            try XCTUnwrap(PDFDocument(url: cards.files[0])?.page(at: 0)).bounds(for: .mediaBox).width, 595.28,
            accuracy: 0.1)
    }
    func testRecipeValidationAndZIP() async throws {
        let inputs = try [image("photo1"), image("photo2")]
        for recipe in Recipe.examples { XCTAssertNil(recipe.failure) }
        let invalid = Recipe(name: "wrong", steps: [.init(tool: .ocr), .init(tool: .split)])
        XCTAssertNotNil(invalid.failure)
        let recipe = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(Recipe.examples[0]))
        let value = try await recipe.run(inputs, folder: stage(), progress: Progress(totalUnitCount: 1))
        try DocumentDisk.verify(value.files[0], pages: 2)
        let zip = try await run(.zip, inputs)
        let output = try await run(.unzip, zip.files)
        XCTAssertEqual(try output.files.map { try Data(contentsOf: $0) }, try inputs.map { try Data(contentsOf: $0) })
    }
    func testSplitThenZIPKeepsBothPDFsInOrder() async throws {
        let labels = ["ALPHA", "BRAVO"]
        let inputs = try labels.map { label in
            let file = folder.appending(path: label + ".pdf")
            try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 200)).writePDF(to: file) { ctx in
                ctx.beginPage()
                (label as NSString).draw(at: CGPoint(x: 30, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 24)])
            }
            return file
        }
        let recipe = Recipe(name: "拆页归档", steps: [.init(tool: .split), .init(tool: .zip)])
        let archive = try await recipe.run(inputs, folder: stage(), progress: Progress(totalUnitCount: 1))
        let output = try await run(.unzip, archive.files)
        XCTAssertEqual(output.files.map(\.lastPathComponent), ["第001页.pdf", "第001页 (2).pdf"])
        for (file, label) in zip(output.files, labels) {
            let pdf = try XCTUnwrap(PDFDocument(url: file))
            XCTAssertEqual(pdf.pageCount, 1)
            XCTAssertEqual(pdf.page(at: 0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines), label)
        }
    }
    func testZIPReservesExistingSuffixesIgnoringCase() async throws {
        let names = ["A.txt", "a (2).txt", "a.txt"]
        let inputs = try names.map { name in
            let file = try stage().appending(path: name)
            try Data(name.utf8).write(to: file)
            return file
        }
        let archive = try await run(.zip, inputs)
        let output = try await run(.unzip, archive.files)
        XCTAssertEqual(output.files.map(\.lastPathComponent), ["A.txt", "a (2).txt", "a (3).txt"])
        XCTAssertEqual(try output.files.map { try Data(contentsOf: $0) }, names.map { Data($0.utf8) })
    }
    func testBadInputAndCancellation() throws {
        let invalid = folder.appending(path: "bad.pdf")
        try Data([1, 2, 3]).write(to: invalid)
        XCTAssertThrowsError(try DocumentDisk.verify(invalid))
        let empty = folder.appending(path: "empty.png")
        try Data().write(to: empty)
        XCTAssertThrowsError(try DocumentDisk.verify(empty))
        XCTAssertThrowsError(try DocumentDisk.safe("../x"))
        XCTAssertNotEqual(try DocumentDisk.available(folder, "bad", "pdf"), invalid)
        let progress = Progress(totalUnitCount: 1)
        progress.cancel()
        XCTAssertThrowsError(
            try Imaging.compose(
                [image("input")], paper: .a4, horizontal: false, target: 0, folder: stage(), progress: progress)
        ) { error in
            XCTAssertTrue(error is CancellationError)
        }
    }
    func testBatchPublishingAndRemoval() async throws {
        let original = try image("source")
        let data = try Data(contentsOf: original)
        let record = try await Repository.shared.publish([original, original], name: "副本", operation: "rename")
        XCTAssertEqual(record.names, ["副本-001.png", "副本-002.png"])
        let items = try await Repository.shared.records()
        XCTAssertTrue(items.contains { $0.id == record.id })
        try await Repository.shared.remove(record)
        XCTAssertFalse(FileManager.default.fileExists(atPath: record.folder.path))
        XCTAssertEqual(try Data(contentsOf: original), data)
    }
}
