#if targetEnvironment(simulator)
import Foundation
import PhotosUI
import SwiftUI
import UIKit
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
    func testSourceChangeRejectsLateCSVBeforeHostUpdateAndAcceptsPDFOnce() async throws {
        let folder = try MediaFolder()
        defer { withExtendedLifetime(folder) {} }
        let csv = folder.url.appendingPathComponent("Old.csv")
        try Data("Name,Count\nTea,2\n".utf8).write(to: csv)
        let session = TableSession()
        session.format = .spreadsheetFiles
        let history = ImportRoute.History()
        var previous = ImportRoute.files
        previous.history = history
        session.route = previous
        let old = session.documentImport()
        let host = ImportPicker.Host()
        defer { host.invalidate() }
        host.request(old.picker)
        XCTAssertTrue(history.transfer.begin(.spreadsheetFiles, folder: false))

        // Files vanished without cancellation. No second request or host update yet.
        session.format = .pdf
        XCTAssertNil(session.route)
        XCTAssertNil(old.route)
        host.picked([csv], for: previous.id)
        XCTAssertTrue(history.transfer.needsAlternateRead(for: .spreadsheetFiles))
        old.receive([.document(csv, format: .spreadsheetFiles)])
        old.issue = "Late error"
        XCTAssertFalse(session.busy)
        XCTAssertNil(session.issue)

        let pdf = folder.url.appendingPathComponent("New.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 80, height: 80))
            .writePDF(to: pdf) { $0.beginPage() }
        let next = ImportRoute.files
        session.route = next
        let current = session.documentImport()
        host.request(current.picker)
        old.route = nil
        old.onCancel?()
        XCTAssertEqual(session.route?.id, next.id)
        host.picked([pdf], for: next.id)
        XCTAssertEqual(session.status, "正在读取PDF")
        session.cancel() // Check dispatch only, without relying on Vision.
        try await finish(session)
        current.receive([.document(pdf, format: .pdf)])
        XCTAssertFalse(session.busy)
        XCTAssertNil(session.issue)
    }

    @MainActor
    func testPhotosAndDirectInputRetirePendingFilesAndFolderCallbacks() throws {
        let session = TableSession()
        session.route = .files
        let files = session.documentImport()
        session.pickPhotos()
        XCTAssertNil(session.route)
        let first = try XCTUnwrap(session.photos)
        files.receive([])
        files.onCancel?()
        XCTAssertEqual(session.photos?.id, first.id)
        session.pickPhotos()
        let second = try XCTUnwrap(session.photos)
        session.receivePhotos([], for: first)
        XCTAssertEqual(session.photos?.id, second.id)
        XCTAssertNil(session.issue)

        session.route = .folder
        XCTAssertNil(session.photos)
        let folder = session.documentImport()
        folder.route = nil
        session.format = .pdf
        session.format = .images
        folder.receive([])
        XCTAssertNil(session.issue)

        // Paste and drop share this entry. Even a rejected count supersedes Files.
        session.route = .files
        let pending = session.documentImport()
        session.receive([], for: session.importID, format: .images)
        XCTAssertNil(session.route)
        XCTAssertNotNil(session.issue)
        session.issue = nil
        pending.issue = "Stale"
        pending.receive([])
        XCTAssertNil(session.issue)
        XCTAssertFalse(session.busy)
    }

    @MainActor
    func testFolderHandoffAndDirectReplacementEachReadOneSelection() async throws {
        let folder = try MediaFolder()
        defer { withExtendedLifetime(folder) {} }
        let file = folder.url.appendingPathComponent("Current.csv")
        try Data("Item,Count\nCoffee,0012\n".utf8).write(to: file)
        let session = TableSession()
        session.format = .spreadsheetFiles
        for direct in [false, true] {
            session.route = direct ? .files : .folder
            let picker = session.documentImport()
            let item = ImportItem.document(file, format: .spreadsheetFiles)
            if direct {
                session.receive([item], for: session.importID, format: .spreadsheetFiles)
            } else {
                picker.route = nil
                picker.issue = nil // Reusing a folder also clears the picker notice.
                picker.receive([item])
            }
            XCTAssertNil(session.route)
            picker.onCancel?()
            try await finish(session)
            XCTAssertEqual(session.fileLabels, ["Current.csv"])
            XCTAssertEqual(session.tables.first?.rows.last, ["Coffee", "0012"])
            XCTAssertNil(session.issue)
            session.clear()
            picker.receive([])
            XCTAssertNil(session.issue)
        }
    }

    @MainActor
    func testCSVSelectionUsesADataGridAndReturnsAnEditableTextWorkbook() async throws {
        let session = TableSession()
        let input = Data("Label,Value\n00123,13.50\nQuoted,\"1,234.00\"\nPlain,=2+2\n".utf8)
        session.load(.spreadsheetFiles) { folder in
            let file = folder.appendingPathComponent("original.csv")
            try input.write(to: file)
            return [file]
        }
        try await finish(session)
        XCTAssertTrue(session.fileInput)
        XCTAssertNil(session.issue)
        XCTAssertEqual(session.fileLabels, ["original.csv"])
        let before = try XCTUnwrap(session.tables.first)
        XCTAssertEqual(before.rows[1][0], "00123")
        session.correct(.init(row: 1, column: 0), to: "00031")
        XCTAssertTrue(session.hasUnsavedChanges)
        session.share(.excel, all: false)
        try await finish(session)
        let export = try XCTUnwrap(session.export)
        let converted = try SpreadsheetFiles.read(export.files)
        XCTAssertEqual(converted.tables.first?.rows, session.tables.first?.rows)
        XCTAssertEqual(converted.tables.first?.rows[2][1], "1,234.00")
        XCTAssertEqual(converted.tables.first?.rows[3][1], "=2+2")
        XCTAssertTrue(session.hasUnsavedChanges)
        session.clear()
        XCTAssertFalse(session.fileInput)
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
