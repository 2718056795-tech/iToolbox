#if os(macOS) || os(Linux)
import Foundation
import XCTest
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(Vision)
import CoreGraphics
import ImageIO
import Vision
#endif
@testable import ToolboxCore

/// Exercise the exact same documents provided to iPhone users. Only read
/// fixed members of our repository's test zip, never paths from an archive.
final class ImportCheckTests: XCTestCase {
    private func extract(_ name: String, into folder: URL) throws -> URL {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Docs/ImportCheck.zip")
        let bytes = try OfficeText.archiveMember(Data(contentsOf: source), name: name)
        XCTAssertFalse(bytes.isEmpty)
        let file = folder.appendingPathComponent(name)
        try bytes.write(to: file, options: .withoutOverwriting)
        return file
    }

    func testPublishedDocumentImportKit() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pages = try extract("01-Pages.pdf", into: folder)
        let scan = try extract("02-Scan.pdf", into: folder)
        let word = try extract("03-Word.docx", into: folder)
        let windows = try extract("04-Windows.txt", into: folder)
        let subtitle = try extract("05-Subtitles.srt", into: folder)
        let table = try extract("06-Table.csv", into: folder)
        let audio = try extract("07-Speech.m4a", into: folder)
        let photos = try ["08-Camera.png", "09-Coffee.png"].map { try extract($0, into: folder) }
        let list = FilteredFolder(url: folder)
        #if canImport(UniformTypeIdentifiers)
        XCTAssertEqual(try list.files(matching: .images).map(\.lastPathComponent), photos.map(\.lastPathComponent))
        #endif
        for photo in photos {
            let bytes = try Data(contentsOf: photo)
            #if canImport(UniformTypeIdentifiers)
            let copy = try await ImportItem.picked(photo, format: .images).copy(into: folder)
            XCTAssertEqual(bytes, try Data(contentsOf: copy.url))
            #endif
            XCTAssertTrue(bytes.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
        }
        XCTAssertEqual(try list.files(matching: .pdf).map(\.lastPathComponent), ["01-Pages.pdf", "02-Scan.pdf"])
        XCTAssertEqual(try list.files(matching: .documents).count, 5)
        XCTAssertEqual(try list.files(matching: .subtitles).map(\.lastPathComponent), [subtitle.lastPathComponent])
        for (file, phrase) in [(word, "海岸观察记录"), (windows, "中文文档导入成功。"), (table, "| 002 | 灯塔 | 日落 |")] {
            let copy = try await ImportItem.picked(file, format: .documents).copy(into: folder)
            let converted = try DocumentMarkdown.convert(copy.url, title: copy.name)
            XCTAssertTrue(converted.contains(phrase))
            let output = try await MarkdownExport.write(converted, title: copy.name, into: folder)
            XCTAssertEqual(try DocumentMarkdown.convert(output, title: ""), converted)
        }
        let captions = try TimelineNotes.parse(Data(contentsOf: subtitle))
        XCTAssertEqual(captions.map(\.start), [2, 86])
        let srt = try await SRTExport.write(captions, title: "样本", into: folder)
        XCTAssertEqual(try TimelineNotes.parse(Data(contentsOf: srt)), captions)
        XCTAssertEqual(captions.map(\.end), [5, 89])
        #if canImport(PDFKit)
        XCTAssertEqual(try PDFProcessor.inspect(pages, name: "文档").count, 2)
        let text = try DocumentMarkdown.convert(pages, title: "")
        XCTAssertTrue(text.contains("NORTH COAST") && text.contains("LIGHTHOUSE"))
        let recognized = try DocumentMarkdown.convert(scan, title: "")
        XCTAssertTrue(recognized.contains(PDFPageText.notice) && recognized.uppercased().contains("GARDEN"))
        #else
        for file in [pages, scan] {
            XCTAssertTrue(try Data(contentsOf: file).starts(with: Data("%PDF-".utf8)))
        }
        #endif
        #if canImport(AVFoundation)
        let duration = try await AVURLAsset(url: audio).load(.duration)
        XCTAssertEqual(duration.seconds, 4, accuracy: 0.15)
        #else
        XCTAssertGreaterThan(try Data(contentsOf: audio).count, 20000)
        #endif
    }

    #if canImport(Vision)
    func testVisionSeparatesRealSubjectsInPublishedPhotos() throws {
        guard #available(macOS 14.0, *) else { throw XCTSkip("macOS 14 or later required") }
        guard !VNGenerateForegroundInstanceMaskRequest.supportedRevisions.isEmpty else {
            throw XCTSkip("No foreground mask revision available")
        }
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        var successes = 0
        for (name, w, h) in [("09-Coffee.png", 600, 400), ("08-Camera.png", 512, 512)] {
            let input = try extract(name, into: folder)
            let original = try Data(contentsOf: input)
            let output = folder.appendingPathComponent("cutout-" + name)
            do {
                try SubjectCutout.write(input, background: .clear, to: output)
            } catch SubjectCutout.Failure.recognition {
                XCTAssertFalse(files.fileExists(atPath: output.path))
                // Distinguish a hosted machine with no working Vision backend
                // from a failure of the app's decode or composition logic.
                let request = VNGenerateForegroundInstanceMaskRequest()
                let handler = VNImageRequestHandler(url: input, options: [:])
                do {
                    try handler.perform([request])
                    if let mask = request.results?.first, !mask.allInstances.isEmpty {
                        _ = try mask.generateScaledMaskForImage(forInstances: mask.allInstances, from: handler)
                    }
                } catch {
                    let reason = error as NSError
                    throw XCTSkip("System Vision also failed on the original PNG: \(reason.domain) \(reason.code)")
                }
                throw SubjectCutout.Failure.recognition
            } catch SubjectCutout.Failure.noSubject {
                XCTAssertFalse(files.fileExists(atPath: output.path))
                XCTAssertEqual(original, try Data(contentsOf: input))
                print("Vision did not isolate a subject in \(name)")
                continue
            }
            XCTAssertEqual(original, try Data(contentsOf: input))
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(image.width, w)
            XCTAssertEqual(image.height, h)
            let bitmap = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: 4 * w, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo:
                    CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            bitmap.setBlendMode(.copy)
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            let bytes = try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)
            let alphas = withExtendedLifetime(bitmap) { stride(from: 3, to: w * h * 4, by: 4).map { bytes[$0] } }
            let erased = alphas.filter { $0 <= 16 }.count, solid = alphas.filter { $0 >= 239 }.count
            XCTAssertGreaterThan(erased, w * h / 100)
            XCTAssertGreaterThan(solid, w * h / 100)
            print("Vision \(name) cleared \(erased) pixels and retained \(solid) opaque pixels")
            successes += 1
        }
        XCTAssertGreaterThan(successes, 0)
    }
    #endif

    func testFilesWithTemporaryNamesAreValidatedAndOpenedFromTheCapturedData() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let pdf = try extract("01-Pages.pdf", into: folder)
        let data = try Data(contentsOf: pdf)
        try FileManager.default.removeItem(at: pdf)
        for name in ["记录", "记录.tmp", "记录.PDF.TEMP"] {
            let url = folder.appendingPathComponent(name)
            try data.write(to: url)
            XCTAssertTrue(try FilteredFolder(url: folder).files(matching: .pdf).isEmpty)
            let page = ImportItem.picked(url, format: .pdf)
            let note = ImportItem.picked(url, format: .documents)
            try FileManager.default.removeItem(at: url)
            for item in [page, note] {
                let copy = try await item.copy(into: folder)
                XCTAssertEqual(copy.name.lowercased(), "记录.pdf")
                XCTAssertEqual(copy.url.pathExtension, "pdf")
                XCTAssertEqual(try Data(contentsOf: copy.url), data)
                #if canImport(PDFKit)
                XCTAssertEqual(try PDFProcessor.inspect(copy.url, name: copy.name).count, 2)
                XCTAssertTrue(try DocumentMarkdown.convert(copy.url, title: "").contains("LIGHTHOUSE"))
                #endif
                try FileManager.default.removeItem(at: copy.url)
            }
        }
        for name in ["03-Word.docx", "04-Windows.txt"] {
            let source = try extract(name, into: folder)
            let temp = source.appendingPathExtension("tmp")
            try FileManager.default.moveItem(at: source, to: temp)
            let item = ImportItem.picked(temp, format: .documents)
            let copy = try await item.copy(into: folder)
            XCTAssertEqual(copy.name, name)
            let note = try DocumentMarkdown.convert(copy.url, title: "")
            XCTAssertTrue(note.contains(name.hasSuffix(".txt") ? "中文文档导入成功。" : "海岸观察记录"))
        }
    }

    func testTemporarySuffixDoesNotTurnArbitraryFilesIntoPDF() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("文件.tmp")
        for sample in ["text", "PK\u{3}\u{4}%PDF-1.7", "%PDF-fake"] {
            try Data(sample.utf8).write(to: file)
            let opened = try OpenedImport(file, format: .pdf)
            XCTAssertThrowsError(try opened.copy(into: folder))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["文件.tmp"])
        }
        let docx = try extract("03-Word.docx", into: folder)
        try Data(contentsOf: docx).write(to: file)
        XCTAssertThrowsError(try OpenedImport(file, format: .pdf).copy(into: folder))
        #if canImport(PDFKit)
        try Data("%PDF-1.7\nIncomplete".utf8).write(to: file)
        let truncated = try OpenedImport(file, format: .pdf).copy(into: folder)
        XCTAssertThrowsError(try PDFProcessor.inspect(truncated, name: "文件.pdf"))
        XCTAssertThrowsError(try DocumentMarkdown.convert(truncated, title: ""))
        #endif
        XCTAssertThrowsError(try ImportFormat.pdf.importName(for: folder.appendingPathComponent("会议.txt.tmp")))
        XCTAssertThrowsError(try ImportFormat.subtitles.importName(for: file))
        XCTAssertEqual(try ImportFormat.drive.importName(for: file), file)
    }
}
#endif
