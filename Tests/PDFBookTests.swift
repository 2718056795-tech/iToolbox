import XCTest
@testable import ToolboxCore

final class PDFBookTests: XCTestCase {
    private func leaves(_ count: Int, file: String = "A.pdf") -> [PDFLeaf] {
        let url = URL(fileURLWithPath: "/tmp/\(file)")
        return (0..<count).map { PDFLeaf(file: url, name: file, index: $0) }
    }

    func testRetainOnlySourcesReachableFromPagesOrUndo() throws {
        let a = leaves(2), b = leaves(2, file: "B.pdf")
        var book = PDFBook()
        for _ in 0..<24 {
            try book.append(a)
            let previous = book.retentionGeneration
            book.undo()
            XCTAssertNotEqual(previous, book.retentionGeneration)
            XCTAssertTrue(book.retainedFiles.isEmpty)
            XCTAssertFalse(book.canUndo)
        }
        try book.append(a + b)
        try book.select("1-2")
        book.remove()
        book.selectAll()
        for _ in 0..<19 { book.rotate() }
        XCTAssertEqual(book.retainedFiles, [a[0].file, b[0].file])
        book.rotate()
        XCTAssertEqual(book.retainedFiles, [b[0].file])
        for _ in 0..<20 { book.undo() }
        XCTAssertFalse(book.canUndo)
        XCTAssertEqual(book.retainedFiles, [b[0].file])
    }

    func testTableExportKeepsDisplayedPageNumbersAcrossSelectionAndCopies() throws {
        var book = PDFBook()
        try book.append(leaves(5))
        book.reverse()
        XCTAssertEqual(book.tablePages.map(\.number), [1, 2, 3, 4, 5])
        try book.select("2,5")
        XCTAssertEqual(book.tablePages.map(\.number), [2, 5])
        XCTAssertEqual(book.tablePages.map(\.leaf.index), [3, 0])
        try book.duplicate()
        XCTAssertEqual(book.tablePages.map(\.number), [3, 7])
        XCTAssertEqual(book.tablePages.map(\.leaf), book.selectedPages)
    }

    func testSelectionUsesCurrentOrderAcrossFilesAndDeduplicatesRanges() throws {
        var book = PDFBook()
        let a = leaves(3)
        let b = leaves(3, file: "乙.pdf")
        try book.append(a)
        try book.append(b)
        try book.select("1,3-6")
        XCTAssertEqual(book.selectedPages, [a[0], a[2]] + b)
        book.reverse()
        try book.select(" ６， ２－４、3；1 至 2 ")
        XCTAssertEqual(book.selectedPages, [b[2], b[1], b[0], a[2], a[0]])
        book.selectAll()
        XCTAssertEqual(book.selectedPages, book.pages)
        book.selectAll()
        XCTAssertTrue(book.selectedPages.isEmpty)
    }

    func testInvalidSelectionsLeaveOriginalSelectionAndUndoStackIntact() throws {
        var book = PDFBook()
        XCTAssertThrowsError(try book.select("1"))
        let original = leaves(4)
        try book.append(original)
        book.toggle(original[1].id)
        for text in ["", " ", "0", "-1", "+2", "5", "3-2", "1,2-5", "1-2-3", "1--3",
                     "1,,2", "1，", "、1", "1-", "1 2", "2.0", "一", String(repeating: "9", count: 30)] {
            XCTAssertThrowsError(try book.select(text), text) { error in
                XCTAssertTrue(error.localizedDescription.contains("页码"))
            }
            XCTAssertEqual(book.selectedPages, [original[1]], text)
        }
        book.undo()
        XCTAssertTrue(book.pages.isEmpty)
        XCTAssertTrue(book.selected.isEmpty)
        XCTAssertFalse(book.canUndo)
    }

    func testDuplicateCopiesSourceAndRotationWithIndependentIdentity() throws {
        var book = PDFBook()
        try book.append(leaves(3))
        try book.select("1,3")
        book.rotate()
        let originals = book.pages
        XCTAssertEqual(originals.map(\.rotation), [90, 0, 90])
        try book.duplicate()
        XCTAssertEqual(book.pages.map(\.index), [0, 0, 1, 2, 2])
        XCTAssertEqual(Set(book.pages.map(\.id)).count, 5)
        XCTAssertEqual(book.selectedPages, [book.pages[1], book.pages[4]])
        XCTAssertEqual(book.selectedPages.map(\.file), [originals[0].file, originals[2].file])
        XCTAssertEqual(book.pages.map(\.rotation), [90, 90, 0, 90, 90])
        for _ in 0..<3 { book.rotate() }
        XCTAssertEqual(book.pages.map(\.rotation), [90, 0, 0, 90, 0])
        book.remove()
        XCTAssertEqual(book.pages, originals)
        XCTAssertTrue(book.selected.isEmpty)
        book.undo()
        XCTAssertEqual(book.selectedPages.map(\.index), [0, 2])
        for _ in 0..<4 { book.undo() }
        XCTAssertEqual(book.pages, originals)
        XCTAssertEqual(book.selectedPages, [originals[0], originals[2]])
        book.undo()
        XCTAssertEqual(book.pages.map(\.rotation), [0, 0, 0])
    }

    func testMoveTargetsOriginalPositionInBothDirectionsAndUndoRestoresIDs() throws {
        var book = PDFBook()
        let p = leaves(4)
        try book.append(p)
        try book.select("1,3")
        book.move(p[0].id, to: p[3].id)
        XCTAssertEqual(book.pages, [p[1], p[2], p[3], p[0]])
        XCTAssertEqual(book.selectedPages, [p[2], p[0]])
        book.move(p[3].id, to: p[1].id)
        XCTAssertEqual(book.pages, [p[3], p[1], p[2], p[0]])
        book.reverse()
        XCTAssertEqual(book.pages, [p[0], p[2], p[1], p[3]])
        book.undo()
        XCTAssertEqual(book.pages, [p[3], p[1], p[2], p[0]])
        book.undo()
        book.undo()
        XCTAssertEqual(book.pages, p)
        XCTAssertEqual(book.selectedPages, [p[0], p[2]])
    }

    func testLimitFailuresAreAtomicAndDoNotConsumeUndo() throws {
        var book = PDFBook()
        let p = leaves(PDFBook.limit)
        try book.append(p)
        book.selectAll()
        XCTAssertThrowsError(try book.duplicate())
        XCTAssertThrowsError(try book.append(leaves(1)))
        XCTAssertEqual(book.selectedPages, p)
        book.remove()
        XCTAssertTrue(book.pages.isEmpty)
        book.undo()
        XCTAssertEqual(book.selectedPages, p)
        book.undo()
        XCTAssertFalse(book.canUndo)
        XCTAssertTrue(book.pages.isEmpty)
    }

    func testEmptyActionsAndMissingIDsDoNotCreateUndoSteps() throws {
        var book = PDFBook()
        let page = leaves(1)[0]
        try book.append([page])
        try book.append([])
        book.toggle(UUID())
        book.toggle(page.id)
        book.toggle(page.id)
        book.remove()
        try book.duplicate()
        book.rotate()
        book.reverse()
        book.move(page.id, to: page.id)
        book.move(UUID(), to: page.id)
        book.move(page.id, to: UUID())
        XCTAssertEqual(book.pages, [page])
        book.undo()
        book.undo()
        XCTAssertFalse(book.canUndo)
        XCTAssertTrue(book.pages.isEmpty)
    }

    func testRepeatedImportUsesFreshIDsAndHistoryIsBounded() throws {
        var book = PDFBook()
        let page = leaves(1)[0]
        try book.append([page, page])
        try book.append([page])
        XCTAssertEqual(Set(book.pages.map(\.id)).count, 3)
        book.selectAll()
        for _ in 0..<21 { book.rotate() }
        for _ in 0..<20 { book.undo() }
        XCTAssertFalse(book.canUndo)
        XCTAssertEqual(book.pages.map(\.rotation), [90, 90, 90])
    }
}
