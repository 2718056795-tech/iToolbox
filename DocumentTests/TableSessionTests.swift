#if targetEnvironment(simulator)
import Foundation
import XCTest
@testable import iToolbox

final class TableSessionTests: XCTestCase {
    private let table = ExtractedTable(page: 1, number: 1, estimated: false,
                                       rows: [["Item", "Count"], ["Coffee", "12"]])
    private let position = ExtractedTable.Position(row: 1, column: 0)

    @MainActor
    private func finish(_ session: TableSession) async throws {
        for _ in 0..<500 {
            if !session.busy { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Table export did not finish")
    }

    @MainActor
    func testUnchangedAndRevertedTextDoNotPromptButUnmergingDoes() throws {
        var marked = table
        marked.flagged.insert(position)
        let conflict = try XCTUnwrap(ExtractedTable.structured([
            .init(rows: 0...0, columns: 0...1, text: "Total"),
            .init(rows: 0...0, columns: 0...2, text: "Total"),
            .init(rows: 1...1, columns: 2...2, text: "7")
        ], page: 2, number: 1))
        let session = TableSession(tables: [marked, conflict])
        XCTAssertFalse(session.hasUnsavedChanges)
        session.correct(position, to: "Coffee")
        XCTAssertTrue(session.tables[0].flagged.isEmpty)
        XCTAssertFalse(session.hasUnsavedChanges)
        session.correct(position, to: "Tea")
        XCTAssertTrue(session.hasUnsavedChanges)
        session.correct(position, to: "Coffee")
        XCTAssertFalse(session.hasUnsavedChanges)
        session.selection = 1
        session.unmergeConflicts()
        session.selection = 0
        XCTAssertEqual(session.tables[1].rows, conflict.rows)
        XCTAssertTrue(session.tables[1].conflictingMerges.isEmpty)
        XCTAssertTrue(session.hasUnsavedChanges)
        session.clear()
        XCTAssertTrue(session.tables.isEmpty)
        XCTAssertFalse(session.hasUnsavedChanges)
    }

    @MainActor
    func testOnlyPublishedSheetsResetTheirEditsAndSavedValuesBecomeTheBaseline() async throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let repository = Repository(root: root.appending(path: "copies"))
        var second = table
        second.page = 2
        let session = TableSession(tables: [table, second], repository: repository)
        session.correct(position, to: "First")
        session.selection = 1
        XCTAssertTrue(session.hasUnsavedChanges)
        session.correct(position, to: "Second")
        session.share(.csv, all: false)
        try await finish(session)
        let shared = try XCTUnwrap(session.export?.files.first)
        XCTAssertEqual(try Data(contentsOf: shared), session.tables[1].csv())
        session.export = nil
        XCTAssertTrue(session.hasUnsavedChanges)
        XCTAssertNil(session.savedFormat)

        session.share(.csv, all: false, save: true)
        try await finish(session)
        XCTAssertNil(session.exportIssue)
        XCTAssertEqual(session.savedFormat, .csv)
        XCTAssertTrue(session.hasUnsavedChanges)
        session.selection = 0
        session.correct(position, to: "Coffee")
        XCTAssertFalse(session.hasUnsavedChanges)
        session.correct(position, to: "Updated")
        session.share(.csv, all: true, save: true)
        try await finish(session)
        XCTAssertNil(session.exportIssue)
        XCTAssertFalse(session.hasUnsavedChanges)
        let records = try await repository.records()
        let saved = try XCTUnwrap(records.first { $0.files.count == 2 })
        XCTAssertEqual(try saved.files.map { try Data(contentsOf: $0) }, session.tables.map { $0.csv() })
        session.clearExportFeedback()
        XCTAssertFalse(session.hasUnsavedChanges)
        session.correct(position, to: "Coffee")
        XCTAssertTrue(session.hasUnsavedChanges)
        session.correct(position, to: "Updated")
        XCTAssertFalse(session.hasUnsavedChanges)
    }

    @MainActor
    func testFailedJoinRetainsBothSheetsUntilTheCorrectedWorkbookIsSaved() async throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let repository = Repository(root: root.appending(path: "copies"))
        var second = table
        second.page = 2
        let session = TableSession(tables: [table, second], repository: repository)
        session.correct(position, to: "Morning")
        session.selection = 1
        session.correct(position, to: "Evening")
        let header = ExtractedTable.Position(row: 0, column: 0)
        session.correct(header, to: "Product")
        session.share(.excel, all: true, join: true, save: true)
        XCTAssertNotNil(session.exportIssue)
        XCTAssertNil(session.savedFormat)
        XCTAssertTrue(session.hasUnsavedChanges)
        XCTAssertEqual(session.selection, 1)
        session.correct(header, to: "Item")
        XCTAssertNil(session.exportIssue)
        XCTAssertTrue(session.hasUnsavedChanges)
        session.share(.excel, all: true, join: true, save: true)
        try await finish(session)
        XCTAssertNil(session.exportIssue)
        XCTAssertEqual(session.savedFormat, .excel)
        XCTAssertFalse(session.hasUnsavedChanges)
        let records = try await repository.records()
        XCTAssertEqual(records.count, 1)
        let file = try XCTUnwrap(records.first?.files.first)
        let data = try OfficeText.archiveMember(Data(contentsOf: file), name: "xl/worksheets/sheet1.xml")
        let xml = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(xml.contains("Morning"))
        XCTAssertTrue(xml.contains("Evening"))
        XCTAssertFalse(xml.contains("Coffee"))
        XCTAssertFalse(xml.contains("Product"))
        XCTAssertEqual(session.tables.count, 2)
    }

    @MainActor
    func testCancelledAndFailedPublicationRetainCorrections() async throws {
        let root = try DocumentDisk.job()
        defer { DocumentDisk.clean(root) }
        let blocked = root.appending(path: "occupied")
        let original = Data("occupied".utf8)
        try original.write(to: blocked)
        let session = TableSession(tables: [table], repository: Repository(root: blocked))
        session.correct(position, to: "Retained")
        session.share(.csv, all: true, save: true)
        session.cancel()
        try await finish(session)
        XCTAssertNil(session.savedFormat)
        XCTAssertNil(session.exportIssue)
        XCTAssertTrue(session.hasUnsavedChanges)
        session.share(.csv, all: true, save: true)
        try await finish(session)
        XCTAssertNotNil(session.exportIssue)
        XCTAssertNil(session.savedFormat)
        XCTAssertEqual(session.tables[0].rows[1][0], "Retained")
        XCTAssertTrue(session.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: blocked), original)
    }
}
#endif
