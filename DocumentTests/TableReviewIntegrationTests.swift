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

    func testCurrencyExportFromReviewAndWorkflowUsesTheSameNumberFormats() async throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let table = ExtractedTable(page: 1, number: 1, estimated: false, rows: [
            ["Item", "Price"], ["A", "¥1,234.50"], ["B", "-¥19.00"], ["C", "$00042.00"]
        ])
        func directory(_ name: String) throws -> URL {
            let url = root.appending(path: name)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            return url
        }
        func part(_ url: URL, _ name: String = "worksheets/sheet1.xml") throws -> String {
            let member = try OfficeText.archiveMember(Data(contentsOf: url), name: "xl/" + name)
            return String(decoding: member, as: UTF8.self)
        }
        let reader = TableReader()
        let plain = try await reader.export([table], as: .excel, into: directory("plain"))
        let literal = try part(XCTUnwrap(plain.first))
        XCTAssertTrue(literal.contains("¥1,234.50"))
        XCTAssertFalse(literal.contains("<v>"))
        let defaultWorkflow = try await Composer.workbook([table], .excel, directory("default-flow"))
        let defaultFile = try XCTUnwrap(defaultWorkflow.files.first)
        XCTAssertEqual(defaultFile.pathExtension, "xlsx")
        XCTAssertEqual(try part(defaultFile), literal, "工作流默认应与独立提取一样保留金额原文")
        let files = try await reader.export([table], as: .excel, into: directory("standalone"),
                                            calculateFormattedNumbers: true)
        let workflow = try await Composer.workbook([table], .excel, directory("flow"),
                                                   calculateFormattedNumbers: true)
        let standalone = try XCTUnwrap(files.first)
        let preview = try XCTUnwrap(workflow.files.first)
        let sheet = try part(standalone)
        XCTAssertEqual(try part(preview), sheet)
        XCTAssertTrue(sheet.contains("<v>1234.50</v>"))
        XCTAssertTrue(sheet.contains("<v>-19.00</v>"))
        XCTAssertTrue(sheet.contains(">$00042.00</t>"))
        let styles = try part(standalone, "styles.xml")
        XCTAssertTrue(styles.contains("&quot;¥&quot;#,##0.00"))
        XCTAssertEqual(try part(preview, "styles.xml"), styles)
        let csv = try await reader.export([table], as: .csv, into: directory("csv"), calculateFormattedNumbers: true)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(csv.first)), table.csv())
        XCTAssertEqual(table.rows[1][1], "¥1,234.50")
    }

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

    @MainActor
    func testExportPreviewCanReturnToTheSameCorrectionAndSaveAnotherFormat() async throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let repository = Repository(root: root.appending(path: "Library"))
        let session = DocumentSession()
        defer { session.finish() }
        session.addCaptures { folder, _ in
            let file = folder.appending(path: "Table.png")
            let image = Imaging.canvas(CGSize(width: 320, height: 200)) { _ in
                ("Item     Amount\nA        -1.25" as NSString).draw(at: CGPoint(x: 20, y: 30),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 24), .foregroundColor: UIColor.black])
            }
            try XCTUnwrap(image.pngData()).write(to: file)
            return [file]
        }
        await session.work?.value
        let source = try XCTUnwrap(session.files.first)
        let original = try Data(contentsOf: source)
        session.preview = DocumentProduct(files: [], earlierMiss: true,
            tables: [ReviewTable(table: ordinary, input: .image(source))])
        let position = ExtractedTable.Position(row: 1, column: 1)
        session.preview?.tables[0].table.correct(position, to: "-17.25")
        let table = try XCTUnwrap(session.preview?.tables.first?.table)
        var csv: DocumentProduct?
        session.tablePreview([table], as: .csv) { csv = $0 }
        await session.work?.value
        let exported = try XCTUnwrap(csv)
        let file = try XCTUnwrap(exported.files.first)
        XCTAssertTrue(exported.earlierMiss)
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("-17.25"))
        XCTAssertEqual(session.preview?.tables.first?.table.rows[1][1], "-17.25")
        XCTAssertEqual(session.pendingCaptures, [source])
        XCTAssertEqual(session.preview?.files, [])
        do {
            _ = try await session.publish(exported.files, captures: [], name: "/", operation: "workflow",
                                          repository: repository)
            XCTFail("Invalid name was saved")
        } catch { XCTAssertTrue(error is DocumentIssue) }
        session.preview?.tables[0].table.correct(position, to: "-28.75")
        var excel: DocumentProduct?
        let revised = try XCTUnwrap(session.preview?.tables.first?.table)
        session.tablePreview([revised], as: .excel) { excel = $0 }
        await session.work?.value
        let workbook = try XCTUnwrap(excel)
        let record = try await session.publish(workbook.files, captures: [], name: "Corrected",
                                               operation: "workflow", repository: repository)
        let records = try await repository.records()
        XCTAssertEqual(records.map(\.id), [record.id])
        let saved = try XCTUnwrap(record.files.first)
        XCTAssertEqual(saved.lastPathComponent, "Corrected.xlsx")
        let xml = try OfficeText.archiveMember(Data(contentsOf: saved), name: "xl/worksheets/sheet1.xml")
        let sheet = String(decoding: xml, as: UTF8.self)
        XCTAssertTrue(sheet.contains("-28.75"))
        XCTAssertFalse(sheet.contains("-17.25"))
        XCTAssertEqual(session.preview?.tables.first?.table.rows[1][1], "-28.75")
        XCTAssertEqual(session.pendingCaptures, [source])
        XCTAssertEqual(try Data(contentsOf: source), original)
        withExtendedLifetime((exported, workbook)) {}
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
