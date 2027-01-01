#if os(iOS) && canImport(iToolbox)
import PDFKit
import UIKit
import XCTest
@testable import iToolbox

final class PDFSelectionImageTests: XCTestCase {
    private func directory() throws -> URL {
        let url = try DocumentDisk.job()
        addTeardownBlock { DocumentDisk.clean(url) }
        return url
    }

    private func document(_ name: String, pages: Int) throws -> URL {
        let file = try directory().appendingPathComponent(name)
        let bounds = CGRect(x: 0, y: 0, width: 160, height: 240)
        try UIGraphicsPDFRenderer(bounds: bounds).writePDF(to: file) { context in
            for index in 0..<pages {
                context.beginPage()
                let canvas = context.cgContext
                canvas.setFillColor((index == 0 ? UIColor.green : UIColor.yellow).cgColor)
                canvas.fill(bounds)
                if index == 1 {
                    // Only the second page has a red top and a blue bottom.
                    canvas.setFillColor(UIColor.red.cgColor)
                    canvas.fill(CGRect(x: 0, y: 0, width: 160, height: 120))
                    canvas.setFillColor(UIColor.blue.cgColor)
                    canvas.fill(CGRect(x: 0, y: 120, width: 160, height: 120))
                }
            }
        }
        return file
    }

    @MainActor
    private func finish(_ session: PDFSession) async throws {
        for _ in 0..<500 where session.busy { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(session.busy)
        XCTAssertNil(session.failure)
        XCTAssertNil(session.importIssue)
    }

    // Decode the exported bytes, not a thumbnail or a PDF rotation property.
    // Sample away from the boundary so JPEG chroma subsampling is harmless.
    private func assertClockwiseSecondPage(_ url: URL) throws {
        let image = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage)
        XCTAssertGreaterThan(image.width, image.height)
        XCTAssertEqual(image.width * 2, image.height * 3)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
        for (x, dominant) in [(image.width / 4, 2), (3 * image.width / 4, 0)] {
            let rect = CGRect(x: CGFloat(x), y: CGFloat(image.height / 2), width: 1, height: 1)
            let sample = try XCTUnwrap(image.cropping(to: rect))
            context.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let rgba = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            XCTAssertGreaterThan(rgba[dominant], 200)
            XCTAssertLessThan(rgba[2 - dominant], 55)
            XCTAssertLessThan(rgba[1], 55)
        }
    }

    @MainActor
    func testFirstHandoffRendersOnlyClockwiseSecondPageAcrossAllFormats() async throws {
        let file = try document("山海手记.pdf", pages: 3)
        let original = try Data(contentsOf: file)
        let workspace = PDFSession()
        workspace.add([.picked(file, format: .pdf)])
        try await finish(workspace)
        workspace.edit {
            try $0.select("2")
            $0.rotate()
        }
        let selected = try XCTUnwrap(workspace.book.selectedPages.first)
        XCTAssertEqual(selected.index, 1)
        XCTAssertEqual(selected.rotation, 90)
        XCTAssertNil(workspace.output)
        workspace.prepare(.png)
        try await finish(workspace)
        let session = MediaSession()
        do {
            let launch = try XCTUnwrap(workspace.action)
            XCTAssertEqual(launch.tool, .png)
            XCTAssertEqual(launch.files.count, 1)
            XCTAssertNotEqual(launch.files.first, selected.file)
            session.usePDFSnapshot(launch.files, retainedBy: try XCTUnwrap(launch.sourceFolder),
                                   pdfStem: launch.pdfStem)
            workspace.action = nil
        }
        await session.work?.value
        XCTAssertNil(session.failure)
        XCTAssertEqual(session.inputs.first?.sourceName, tr("选页-山海手记.pdf", "Selection-山海手记.pdf"))
        let files = session.inputs
        let snapshot = try XCTUnwrap(files.first?.url)
        let snapshotBytes = try Data(contentsOf: snapshot)
        XCTAssertEqual(PDFDocument(url: snapshot)?.pageCount, 1)
        for (format, name) in [(DocumentTool.png, "第001页.png"), (.jpg, "第001页.jpg"),
                               (.long, tr("长图.png", "Long image.png"))] {
            session.resetResults()
            session.perform(importing: false) { directory, _ in
                try await MediaProcessor.run(.fromPDF, files, nil, "", directory, pdfFormat: format)
            }
            await session.work?.value
            XCTAssertNil(session.failure)
            let batch = try XCTUnwrap(session.results.first)
            XCTAssertEqual(batch.files.map { $0.url.lastPathComponent }, [name])
            try assertClockwiseSecondPage(XCTUnwrap(batch.files.first?.url))
            XCTAssertEqual(try Data(contentsOf: snapshot), snapshotBytes)
        }
        XCTAssertEqual(workspace.book.selectedPages, [selected])
        XCTAssertNil(workspace.output)
        XCTAssertEqual(try Data(contentsOf: file), original)
    }

    @MainActor
    func testSplitContinuationKeepsOrderAndSharesOneLongImagePerPDF() async throws {
        let workspace = PDFSession()
        workspace.add([.picked(try document("分册.pdf", pages: 3), format: .pdf)])
        try await finish(workspace)
        workspace.edit {
            try $0.select("2-3")
            $0.rotate()
        }
        workspace.export(.split)
        try await finish(workspace)
        let session = MediaSession()
        do {
            let export = try XCTUnwrap(workspace.output)
            session.usePDFSnapshot(export.files.map(\.url), retainedBy: export.folder)
            workspace.reset()
        }
        await session.work?.value
        XCTAssertNil(session.failure)
        let files = session.inputs
        XCTAssertEqual(files.compactMap(\.sourceName), ["第001页.pdf", "第002页.pdf"])
        session.perform(importing: false) { directory, _ in
            try await MediaProcessor.run(.fromPDF, files, nil, "", directory, pdfFormat: .long)
        }
        await session.work?.value
        XCTAssertNil(session.failure)
        let batch = try XCTUnwrap(session.results.first)
        let suffix = tr("长图.png", "Long image.png")
        XCTAssertEqual(batch.files.map { $0.url.lastPathComponent }, ["001-" + suffix, "002-" + suffix])
        let first = try XCTUnwrap(batch.files.first?.url)
        try assertClockwiseSecondPage(first)
        let last = try XCTUnwrap(batch.files.last?.url)
        XCTAssertNotEqual(try Data(contentsOf: first), try Data(contentsOf: last))
        let single = try await batch.prepared(name: "分册", only: last)
        defer { withExtendedLifetime(single.folder) {} }
        XCTAssertEqual(single.files.map { $0.url.lastPathComponent }, ["分册-002.png"])
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(single.files.first?.url)), try Data(contentsOf: last))
    }

    func testLongSplittingIsOptionalAndMapsEveryPartToItsOriginalPages() async throws {
        let first = try document("报告.pdf", pages: 12)
        let other = try document("小票.pdf", pages: 1)
        let input = try Data(contentsOf: first)
        let folder = try directory()
        let progress = Progress(totalUnitCount: 1)
        var step = DocumentStep(tool: .long)
        XCTAssertNil(step.splitLong)
        step.splitLong = true
        let copy = try JSONDecoder().decode(DocumentStep.self, from: JSONEncoder().encode(step))
        XCTAssertEqual(copy.splitLong, true)
        var sources = PageSources()
        let names = (1...12).map { folder.appendingPathComponent("input-\($0).png") }
        sources.pages[first] = names.map { [$0] }
        sources.pages[other] = [[other]]
        let result = try await copy.run([first,other], in: folder, progress: progress, sources: sources)
        XCTAssertEqual(result.longImageCounts, [2,1])
        XCTAssertEqual(result.files.count, 3)
        XCTAssertEqual(progress.completedUnitCount, 13)
        let expected = [Set(names.prefix(11)),Set(names.suffix(1)),Set([other])]
        for (i, file) in result.files.enumerated() {
            try autoreleasepool {
                let raster = try XCTUnwrap(UIImage(contentsOfFile: file.path)?.cgImage)
                XCTAssertEqual(raster.width, 1200)
                XCTAssertEqual(raster.height, i == 0 ? 19800 : 1800)
                XCTAssertEqual(result.pageSources.page(file, 0), expected[i])
            }
        }
        XCTAssertEqual(try Data(contentsOf: first), input)
    }

    @MainActor
    func testSecondLongImageFailureIdentifiesSameNamedPDFAndRollsBackBatch() async throws {
        // At 1200 pixels wide each page is 1800 pixels high. The second
        // document exceeds the 20,000 pixel limit after the first has rendered.
        let originals = try [document("报告.pdf", pages: 1), document("报告.pdf", pages: 12)]
        let before = try originals.map { try Data(contentsOf: $0) }
        let session = MediaSession()
        session.importPDFs(ImportItem.documents(originals, format: .pdf))
        await session.work?.value
        XCTAssertNil(session.failure)
        let files = session.inputs
        XCTAssertEqual(files.compactMap(\.sourceName), ["报告.pdf", "报告.pdf"])
        XCTAssertEqual(Set(files.map(\.url)).count, 2)
        let progress = Progress(totalUnitCount: 1)
        let output = try directory()
        session.perform(importing: false, progress: progress) { _, _ in
            try await MediaProcessor.run(.fromPDF, files, nil, "", output, progress: progress, pdfFormat: .long)
        }
        await session.work?.value
        let error = try XCTUnwrap(session.operationFailure)
        XCTAssertTrue(error.contains(tr("第 2 个文件", "File 2")))
        XCTAssertTrue(error.contains("报告.pdf"))
        XCTAssertTrue(error.contains(tr("2400 万像素", "24 MP")))
        XCTAssertEqual(progress.completedUnitCount, 1)
        for file in files { XCTAssertFalse(error.contains(file.url.lastPathComponent)) }
        XCTAssertTrue(session.results.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
        XCTAssertEqual(try session.inputs.map { try Data(contentsOf: $0.url) }, before)
        XCTAssertEqual(try originals.map { try Data(contentsOf: $0) }, before)

        session.resetResults()
        session.perform(importing: false) { directory, _ in
            try await MediaProcessor.run(.fromPDF, files, nil, "", directory, pdfFormat: .jpg)
        }
        await session.work?.value
        XCTAssertNil(session.failure)
        let batch = try XCTUnwrap(session.results.first)
        XCTAssertEqual(batch.files.count, 13)
        XCTAssertEqual(batch.files.first?.url.lastPathComponent, "001-第001页.jpg")
        XCTAssertEqual(batch.files.last?.url.lastPathComponent, "002-第012页.jpg")
    }

    func testLongImageRejectsChangedPageRangesEvenWhenTheBatchTotalMatches() throws {
        let first = try document("first.pdf", pages: 1)
        let second = try document("second.pdf", pages: 1)
        let third = try document("third.pdf", pages: 2)
        let single = try Data(contentsOf: second)
        let double = try Data(contentsOf: third)
        let output = try directory()
        let progress = Progress(totalUnitCount: 1)
        XCTAssertThrowsError(try PDFImageExport.run([first, second, third], format: .long, in: output,
                                                   progress: progress, splitLong: true) { index, _, _ in
            guard index == 0 else { return }
            do {
                try double.write(to: second, options: .atomic)
                try single.write(to: third, options: .atomic)
            } catch {
                XCTFail("Could not swap the two synthetic PDFs: \(error)")
            }
        }) {
            XCTAssertEqual(($0 as? PDFImageExport.FileFailure)?.index, 1)
        }
        XCTAssertEqual(try Data(contentsOf: second), double)
        XCTAssertEqual(try Data(contentsOf: third), single)
        XCTAssertEqual(progress.completedUnitCount, 1)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
    }

    func testBatchPreflightAttributesUnreadablePDFAndPreservesCancellation() throws {
        let first = try document("首页.pdf", pages: 1)
        let bad = try directory().appendingPathComponent("损坏.pdf")
        try Data("not a PDF".utf8).write(to: bad)
        let output = try directory()
        let progress = Progress(totalUnitCount: 1)
        XCTAssertThrowsError(try PDFImageExport.run([first, bad], format: .long, in: output, progress: progress)) {
            guard let failure = $0 as? PDFImageExport.FileFailure else { return XCTFail("Missing file identity") }
            XCTAssertEqual(failure.index, 1)
            XCTAssertEqual(failure.name, "损坏.pdf")
            XCTAssertTrue(failure.localizedDescription.contains("损坏.pdf"))
        }
        // A regular file cannot contain a staging directory. The system
        // error may include the generated directory name or the host path.
        XCTAssertThrowsError(try PDFImageExport.run([first], format: .long, in: bad, progress: progress)) {
            XCTAssertEqual($0.localizedDescription, DocumentIssue.write.localizedDescription)
        }
        XCTAssertEqual(try Data(contentsOf: bad), Data("not a PDF".utf8))
        progress.cancel()
        XCTAssertThrowsError(try PDFImageExport.run([first, bad], format: .long, in: output, progress: progress)) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: output.path).isEmpty)
    }
}
#endif
