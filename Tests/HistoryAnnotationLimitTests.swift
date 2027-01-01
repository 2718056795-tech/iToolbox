import Foundation
import XCTest
@testable import ToolboxCore

final class HistoryAnnotationLimitTests: XCTestCase {
    func testCharacterBoundariesKeepTheWholeDraft() {
        for field in [ChargeAnnotationInput.Field.liveNote, .note, .cable] {
            let limit = field == .cable ? 60 : 80
            for offset in [-11, -10, -1, 0, 1] {
                let text = String(repeating: "充", count: limit + offset - 2) + "👩🏽‍🔧e\u{301}"
                let input = ChargeAnnotationInput(text, for: field)
                XCTAssertEqual(input.text, text)
                XCTAssertEqual(input.limit, limit)
                XCTAssertEqual(input.count, limit + offset)
                XCTAssertEqual(input.nearLimit, offset >= -10)
                XCTAssertEqual(input.exceedsLimit, offset > 0)
            }
        }
    }

    func testOnlyEditorTrimsBeforeCheckingLength() {
        let note = String(repeating: "头", count: 78) + " 7"
        let cable = String(repeating: "线", count: 58) + " 9"
        let raw = "\t\(note)\n"
        let live = ChargeAnnotationInput(raw, for: .liveNote)
        XCTAssertEqual(live.text, raw)
        XCTAssertTrue(live.exceedsLimit)
        let editor = ChargeAnnotationInput(raw, for: .note)
        XCTAssertEqual(editor.text, note)
        XCTAssertFalse(editor.exceedsLimit)
        let wire = ChargeAnnotationInput("  \(cable)  ", for: .cable)
        XCTAssertEqual(wire.text, cable)
        XCTAssertFalse(wire.exceedsLimit)
        XCTAssertEqual(ChargeAnnotationInput(" \t\n", for: .note).text, "")
    }

    func testLivePrefixAndArchivedCorrectionStayWithOriginalSession() throws {
        var book = HistoryBook()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        func sample(_ second: Double, connected: Bool) {
            book.record(at: start.addingTimeInterval(second), connected: connected,
                        watts: 10, temperature: 25, identity: nil, adapterKey: nil)
        }
        sample(0, connected: true)
        let id = try XCTUnwrap(book.current?.id)
        let note = String(repeating: "头", count: 79) + "👩🏽‍🔧"
        let cable = String(repeating: "线", count: 59) + "e\u{301}"
        book.annotate(id: id, note: note + "7", cable: cable + "9", load: .light)
        XCTAssertEqual(book.current?.note, note)
        XCTAssertEqual(book.current?.cable, cable)
        sample(1, connected: false)
        sample(2, connected: true)
        XCTAssertEqual(book.archive.first?.note, note)
        book.annotate(id: id, note: "头7", cable: "线9", load: .light)
        XCTAssertEqual(book.archive.first?.note, "头7")
        XCTAssertEqual(book.archive.first?.cable, "线9")
        XCTAssertEqual(book.current?.note, "")
        XCTAssertEqual(book.current?.cable, "")
        XCTAssertEqual(book.current?.load, .unknown)
    }

    func testDistinctLastCharactersRemainComparableAfterReopening() throws {
        var book = HistoryBook()
        let note = String(repeating: "充", count: 79)
        let cable = String(repeating: "线", count: 59)
        // The last pair differs from the first only beyond the persisted limits.
        for (suffix, wire) in [("1", "A"), ("1", "B"), ("2", "A"), ("1X", "AY")] {
            for second in 0...1 {
                book.record(at: Date(timeIntervalSinceReferenceDate: Double(second)), connected: true,
                            watts: 10, temperature: 25, identity: nil, adapterKey: nil)
            }
            let id = try XCTUnwrap(book.current?.id)
            book.annotate(id: id, note: note + suffix, cable: cable + wire, load: .light)
            book.pause()
        }
        let data = try PropertyListEncoder().encode(book.snapshot)
        let entries = try PropertyListDecoder().decode([ChargeEntry].self, from: data)
        let base = try XCTUnwrap(entries.last)
        XCTAssertEqual(entries.first?.note, base.note)
        XCTAssertEqual(entries.first?.cable, base.cable)
        XCTAssertEqual(ChargeMatch.ranked(for: base, among: entries, mode: .charger).map(\.candidate.note), [note + "2"])
        XCTAssertEqual(ChargeMatch.ranked(for: base, among: entries, mode: .cable).map(\.candidate.cable), [cable + "B"])
    }
}
