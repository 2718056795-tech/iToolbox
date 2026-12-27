#if targetEnvironment(simulator)
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import iToolbox

final class TableReviewIntegrationTests: XCTestCase {
    private typealias Cell = ExtractedTable.Cell
    private let ordinary = ExtractedTable(page: 1, number: 1, estimated: false,
                                          rows: [["Item", "Amount"], ["A", "-1.25"]])

    func testIncompletePageCannotPassWorkflowOrSilentExport() throws {
        var page = ExtractedTable.PageResult()
        let body = [Cell(rows: 0...0, columns: 0...1, text: "Item")]
        page.append(body, page: 4)
        page.append([Cell(rows: 0...500, columns: 0...1, text: "123")], page: 4)
        page.append(body, page: 4)
        XCTAssertEqual(page.tables.map(\.number), [1,3])
        XCTAssertThrowsError(try page.completeTables()) { error in
            XCTAssertTrue(error.localizedDescription.contains("500"))
        }
        let alert = try XCTUnwrap(TableExportCheck(page.tables, only: 0, omissions: page.warnings))
        XCTAssertTrue(alert.message.contains("500"))
        XCTAssertFalse(alert.blocked)
        XCTAssertNil(alert.target)
    }

    func testBatchCheckRunsBeforeJoiningAndTargetsTheOtherSheet() throws {
        let reads = [Cell(rows: 0...0, columns: 0...0, text: "Item"),
                     Cell(rows: 0...0, columns: 1...1, text: "Amount"),
                     Cell(rows: 1...1, columns: 1...1, text: "17.25", confidence: 0.35),
                     Cell(rows: 1...1, columns: 1...1, text: "-17.25", confidence: 0.99)]
        var second = try XCTUnwrap(ExtractedTable.structured(reads, page: 2, number: 1))
        XCTAssertNil(TableExportCheck([ordinary,second], only: 0))
        let check = try XCTUnwrap(TableExportCheck([ordinary,second], save: true))
        XCTAssertEqual(check.target, 1)
        XCTAssertTrue(check.save)
        XCTAssertFalse(check.blocked)
        XCTAssertTrue(check.message.contains(second.reviewTitle))
        XCTAssertNotNil(TableExportCheck([second]))
        second.correct(.init(row: 1, column: 1), to: "-17.25")
        XCTAssertNil(TableExportCheck([ordinary,second]))
        XCTAssertEqual(ExtractedTable.joined([ordinary,second])?.rows.last?.last, "-17.25")
        second.flagged.insert(.init(row: 1, column: 1))
        XCTAssertNil(TableExportCheck([second]))
        XCTAssertEqual(TableExportCheck([ordinary,second])?.target, 1)
        XCTAssertEqual(TableExportCheck([ordinary,second])?.blocked, false)
    }

    func testSpanConflictsBlockPublicationUntilUnmerged() async throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let reader = TableReader()
        var second = try XCTUnwrap(ExtractedTable.structured([
            Cell(rows: 0...0, columns: 0...1, text: "Total"),
            Cell(rows: 0...0, columns: 0...2, text: "Total"),
            Cell(rows: 1...1, columns: 2...2, text: "-17.25")
        ], page: 2, number: 1))
        let check = try XCTUnwrap(TableExportCheck([ordinary,second]))
        XCTAssertTrue(check.blocked)
        XCTAssertEqual(check.target, 1)
        for format in TableOutput.allCases {
            do {
                _ = try await reader.export([ordinary,second], as: format, into: root)
                XCTFail("Published an unresolved table")
            } catch is DocumentIssue {}
        }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        second.unmergeConflicts()
        second.correct(.init(row: 1, column: 2), to: "-27.25")
        let files = try await reader.export([ordinary,second], as: .csv, into: root)
        let last = try XCTUnwrap(files.last)
        let text = try PlainNoteText.render(DocumentMarkdown.convert(last, title: ""))
        XCTAssertTrue(text.contains("-27.25"))
        XCTAssertFalse(text.contains("-17.25"))
    }

    func testTIFFCountsEveryPageAndPreviewUsesItsOwnRaster() async throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let file = root.appending(path: "two.tiff")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            file as CFURL, UTType.tiff.identifier as CFString, 2, nil))
        for size in [CGSize(width: 180, height: 90), CGSize(width: 90, height: 180)] {
            let image = Imaging.canvas(size) { context in
                context.setFillColor(UIColor.black.cgColor)
                context.fill(CGRect(x: 12, y: 12, width: 40, height: 16))
            }
            CGImageDestinationAddImage(destination, try XCTUnwrap(image.cgImage), nil)
        }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let reader = TableReader()
        let pages = try await reader.inputs(for: file, format: .images)
        XCTAssertEqual(pages.map(\.number), [1,2])
        guard pages.count == 2 else { return }
        let first = try await reader.preview(pages[0])
        let item = ReviewTable(table: ordinary, input: pages[1])
        let second = try await reader.preview(item.input)
        XCTAssertGreaterThan(first.width, first.height)
        XCTAssertGreaterThan(second.height, second.width)
        do {
            _ = try await reader.preview(.image(file))
            XCTFail("A single-image reference silently opened a multipage file")
        } catch is MediaFailure {}
        do {
            _ = try await reader.batch(Array(repeating: file, count: 16), progress: Progress(totalUnitCount: 1))
            XCTFail("Expanded TIFFs exceeded the batch cap")
        } catch let error as DocumentIssue {
            XCTAssertTrue(error.localizedDescription.contains("30"))
        }
    }
}
#endif
