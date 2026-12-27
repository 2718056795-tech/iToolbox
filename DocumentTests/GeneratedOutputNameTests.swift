#if targetEnvironment(simulator)
import UIKit
import XCTest
@testable import iToolbox

final class GeneratedOutputNameTests: XCTestCase {
    func testFilesSelectionStagesLongNamesBeforeApplyingTheExportLimit() async throws {
        let folder = try DocumentDisk.job()
        defer { DocumentDisk.clean(folder) }
        let stem = String(repeating: "图", count: 80)
        let source = folder.appendingPathComponent(stem + ".pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 120, height: 80))
        try renderer.writePDF(to: source) { context in
            context.beginPage()
            context.cgContext.fill(CGRect(x: 13, y: 12, width: 50, height: 36))
        }
        let items = ImportItem.documents([source, source], format: .pdf)
        let staged = try await DocumentSession.stage(items, in: folder, progress: Progress(totalUnitCount: 1))
        XCTAssertEqual(staged.map(\.lastPathComponent), [String(stem.prefix(71)) + ".pdf", String(stem.prefix(70)) + " (2).pdf"])
        for copy in staged {
            XCTAssertEqual(try Data(contentsOf: source), try Data(contentsOf: copy))
            try DocumentDisk.verify(copy, pages: 1)
        }
        for raw in ["abc/evil.txt", "abc:evil.txt", "abc\\dest.txt", ".hidden.pdf"] {
            XCTAssertThrowsError(try DocumentDisk.importDestination(raw, into: folder, excluding: []))
        }
    }

    func testDuplicateLongPDFNamesSurviveWordAndZIPRoundTrip() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let stems = [
            String(repeating: "A", count: 211),
            String(repeating: "测", count: 70) + "a",
            String(repeating: "B", count: 204) + "👍🏽",
            String(repeating: "卷", count: 70) + "Final"
        ]
        var inputs = [URL]()
        for stem in stems {
            for index in 0...1 {
                let dir = try DocumentDisk.directory(job.appending(path: "input-\(inputs.count)"))
                let pdf = dir.appendingPathComponent(try DocumentDisk.safe(stem + ".pdf"))
                let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 120, height: 80))
                try renderer.writePDF(to: pdf) { page in
                    page.beginPage()
                    page.cgContext.fill(CGRect(x: 10 + CGFloat(index) * 60, y: 12, width: 30, height: 30))
                }
                inputs.append(pdf)
            }
        }
        let words = try WordExport.convert(inputs, mode: .layout, into: job, progress: Progress(totalUnitCount: 1)).files
        let names = words.map(\.lastPathComponent)
        XCTAssertEqual(names, [
            stems[0] + ".docx", String(stems[0].prefix(210)) + " (2).docx",
            stems[1] + ".docx", String(stems[1].prefix(70)) + " (2).docx",
            stems[2] + ".docx", String(repeating: "B", count: 204) + " (2).docx",
            String(stems[3].dropLast()) + ".docx", String(stems[3].prefix(70)) + " (2).docx"
        ])
        XCTAssertTrue(names.allSatisfy { $0.utf8.count < 220 })
        let zip = try ArchiveEngine.run(words, into: job, extract: false, progress: Progress(totalUnitCount: 1))
        let unpacked = try ArchiveEngine.unpack(zip, into: job, progress: Progress(totalUnitCount: 1)).files
        XCTAssertEqual(unpacked.map(\.lastPathComponent), names)
        XCTAssertEqual(try unpacked.map { try Data(contentsOf: $0) }, try words.map { try Data(contentsOf: $0) })
    }

    func testReservedNamesAndDiskCollisionsRebudgetAtTen() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let stem = String(repeating: "A", count: 214)
        let first = try DocumentDisk.available(job, stem, "docx")
        try Data([1]).write(to: first)
        let reserved = Set((2...9).map { String(repeating: "a", count: 210) + " (\($0)).docx" })
        XCTAssertThrowsError(try DocumentDisk.available(job, stem, "docx", excluding: reserved))
        let tenth = try DocumentDisk.available(job, stem, "docx", excluding: reserved, generated: true)
        XCTAssertEqual(tenth.lastPathComponent, String(repeating: "A", count: 209) + " (10).docx")
        XCTAssertEqual(try Data(contentsOf: first), Data([1]))
    }

    func testImportedPDFOrdinalSurvivesLongerWordExtension() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let prefix = String(repeating: "测", count: 70)
        let source = job.appendingPathComponent(prefix + "Final.pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 120, height: 80))
        try renderer.writePDF(to: source) { page in
            page.beginPage()
            page.cgContext.fill(CGRect(x: 10, y: 12, width: 30, height: 30))
        }
        let staging = try DocumentDisk.directory(job.appending(path: "staging"))
        let first = try DocumentDisk.imported(source, into: staging)
        let second = try DocumentDisk.imported(source, into: staging)
        XCTAssertEqual(first.lastPathComponent, source.lastPathComponent)
        XCTAssertEqual(second.lastPathComponent, prefix + "F (2).pdf")
        XCTAssertEqual(try Data(contentsOf: second), try Data(contentsOf: source))
        let words = try WordExport.convert([first, second], mode: .layout, into: job, progress: Progress(totalUnitCount: 1))
        XCTAssertEqual(words.files.map(\.lastPathComponent), [prefix + "Fina.docx", prefix + " (2).docx"])
    }

    func testRejectsUnsafeDiscardedTailEvenForGeneratedNames() throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let long = String(repeating: "a", count: 230)
        for unsafe in [long + "/../b", long + ":b", long + "\\b", long + "\u{0}", long + "\n", "." + long] {
            XCTAssertThrowsError(try DocumentDisk.available(job, unsafe, "docx", generated: true))
        }
        for ext in ["../pdf", "a/b", "a:b", "a\\b", long] {
            XCTAssertThrowsError(try DocumentDisk.available(job, long, ext, generated: true))
        }
        XCTAssertThrowsError(try DocumentDisk.safe(long))
        XCTAssertThrowsError(try DocumentDisk.available(job, String(repeating: "a", count: 216), "pdf"))
    }

    func testPublishReportsOverlongExplicitNameAndFitsAutomaticNames() async throws {
        let job = try DocumentDisk.job()
        defer { DocumentDisk.clean(job) }
        let stem = String(repeating: "a", count: 215)
        let file = job.appendingPathComponent(stem + ".docx")
        try WordDocument.write(to: file) { try $0.append(text: "Generated name test") }
        XCTAssertThrowsError(try DocumentDisk.available(job, stem, "docx"))
        let repository = Repository(root: job.appending(path: "library"))
        do {
            _ = try await repository.publish([file], name: stem, operation: "rename")
            XCTFail("An explicit filename must never be shortened")
        } catch let error as DocumentIssue {
            XCTAssertTrue(error.localizedDescription.contains(tr("文件名过长", "Filename too long")))
            XCTAssertTrue(error.localizedDescription.contains("219"))
        }
        let records = try await repository.records()
        XCTAssertTrue(records.isEmpty)
        let saved = try await repository.publish([file, file], name: nil, operation: "store")
        XCTAssertEqual(saved.names, [String(stem.prefix(214)) + ".docx", String(stem.prefix(210)) + " (2).docx"])
        let original = try Data(contentsOf: file)
        XCTAssertEqual(try saved.files.map { try Data(contentsOf: $0) }, [original, original])
    }
}
#endif
