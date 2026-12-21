import Foundation
import XCTest
@testable import ToolboxCore

final class HistoryTests: XCTestCase {
    private var book = HistoryBook()
    private let origin = Date(timeIntervalSinceReferenceDate: 0)

    private func read(_ seconds: Double, _ watts: Double?, connected: Bool? = true,
                      level: Int? = 40, temperature: Double? = 25, key: String? = "A") {
        book.record(at: origin.addingTimeInterval(seconds), connected: connected, percent: level,
                    watts: watts, temperature: temperature, identity: nil, adapterKey: key)
    }

    func testTimeWeightedInputOnly() throws {
        read(0, 10)
        read(1, 30)
        read(4, 30, level: 42)
        let entry = try XCTUnwrap(book.current)
        XCTAssertEqual(entry.duration, 4)
        XCTAssertEqual(entry.gain, 2)
        XCTAssertEqual(entry.input.peak, 30)
        XCTAssertEqual(entry.input.mean, 27.5)
        XCTAssertEqual(try XCTUnwrap(entry.input.wattHours), 110 / 3600, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(entry.input.deviation), sqrt(325.0 / 12), accuracy: 0.000001)
    }

    func testInvalidIntervalsAndSuspension() throws {
        read(0, 10)
        read(1, nil)
        read(2, 17)
        read(3, .nan)
        read(4, -1)
        read(5, 19)
        XCTAssertNil(book.current?.input.wattHours)
        XCTAssertNil(book.current?.input.mean)
        XCTAssertEqual(book.current?.input.peak, 19)
        read(6, 19)
        read(40, 23)
        XCTAssertEqual(book.archive.first?.input.seconds, 1)
        XCTAssertEqual(book.current?.input.seconds, 0)
        book.pause()
        XCTAssertNil(book.current)
        read(41, 23)
        XCTAssertEqual(book.current?.input.seconds, 0)
        XCTAssertEqual(book.archive.count, 2)
        XCTAssertTrue(book.archive.allSatisfy { $0.events.isEmpty })
    }

    func testDisconnectSwitchAndManualNotes() throws {
        read(0, 18)
        book.annotate(id: try XCTUnwrap(book.current?.id), note: "桌面", cable: "线一", load: .light)
        read(1, 7, level: 39)
        read(2, nil, connected: false)
        read(3, nil, connected: false)
        XCTAssertEqual(book.archive.count, 1)
        let entry = try XCTUnwrap(book.archive.first)
        XCTAssertEqual(entry.events.map(\.kind), [.levelDrop, .powerDrop, .disconnect])
        XCTAssertEqual(entry.title, "手动备注 · 桌面")
        XCTAssertNil(entry.identity)
        read(4, 7)
        XCTAssertEqual(book.current?.note, "")
        read(5, 8, key: "B")
        XCTAssertEqual(book.archive.count, 2)
        XCTAssertEqual(book.current?.input.seconds, 0)
        read(6, nil, connected: nil)
        XCTAssertNil(book.current)
        XCTAssertEqual(book.archive.count, 3)
        XCTAssertTrue(book.archive.first?.events.isEmpty == true)
    }

    func testLossOfIdentityNeverCarriesNotesOrEnergy() throws {
        book.record(at: origin, connected: true, percent: 40, watts: 18, temperature: 25,
                    identity: "Model A", adapterKey: "A")
        book.annotate(id: try XCTUnwrap(book.current?.id), note: "桌面", cable: "线一", load: .light)
        read(1, 12, key: nil)
        XCTAssertEqual(book.archive.first?.identity, "Model A")
        XCTAssertNil(book.current?.identity)
        XCTAssertEqual(book.current?.note, "")
        XCTAssertEqual(book.current?.cable, "")
        XCTAssertNil(book.current?.input.wattHours)
        XCTAssertTrue(book.archive.first?.events.isEmpty == true)
    }

    func testArchiveIsBoundedAndNewestFirst() {
        for i in 0...HistoryBook.limit {
            read(Double(i), nil)
            book.pause()
        }
        XCTAssertEqual(book.archive.count, HistoryBook.limit)
        XCTAssertEqual(book.archive.first?.start, origin.addingTimeInterval(Double(HistoryBook.limit)))
        XCTAssertEqual(book.archive.last?.start, origin.addingTimeInterval(1))
    }

    func testPersistenceAndPrivacy() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = folder.appendingPathComponent("history.plist")
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = HistoryStorage(file: file)
        XCTAssertTrue(try disk.load().isEmpty)
        read(0, 15, key: "key-must-not-persist")
        read(2, 15, key: "key-must-not-persist")
        let id = try XCTUnwrap(book.current?.id)
        book.annotate(id: id, note: "旅行", cable: "短线", load: .medium)
        try disk.save(book.snapshot)
        XCTAssertNil(try Data(contentsOf: file).range(of: Data("key-must-not-persist".utf8)))
        var restored = try HistoryBook(saved: disk.load())
        XCTAssertNil(restored.current)
        XCTAssertEqual(restored.archive.first?.input.mean, 15)
        XCTAssertEqual(restored.archive.first?.title, "手动备注 · 旅行")
        XCTAssertEqual(restored.archive.first?.cable, "短线")
        XCTAssertEqual(restored.archive.first?.load, .medium)
        restored.delete(ids: [id])
        try disk.save(restored.snapshot)
        XCTAssertTrue(try disk.load().isEmpty)
        try Data("incomplete".utf8).write(to: file)
        XCTAssertThrowsError(try disk.load())
    }

    func testChargerAndCableMatching() throws {
        func session(_ name: String, _ cable: String, _ load: ChargeEntry.Load) throws -> ChargeEntry {
            read(0, 10)
            read(1, 10)
            book.annotate(id: try XCTUnwrap(book.current?.id), note: name, cable: cable, load: load)
            book.pause()
            return try XCTUnwrap(book.archive.first)
        }
        let base = try session("桌面", "短线", .light)
        let same = try session("桌面", "长线", .light)
        let mismatched = try session("桌面", "备用", .heavy)
        let other = try session("出差", "短线", .light)
        _ = try session("", "其它", .light)
        let cables = ChargeMatch.ranked(for: base, among: book.archive, mode: .cable)
        XCTAssertEqual(cables.map(\.id), [same.id, mismatched.id])
        XCTAssertTrue(cables.last?.differences.contains("使用负载不同") == true)
        let chargers = ChargeMatch.ranked(for: base, among: book.archive, mode: .charger)
        XCTAssertEqual(chargers.map(\.id), [other.id])
    }

    func testDischargeNeedsUninterruptedObservation() {
        for t in 0...300 {
            read(Double(t), nil, connected: false, level: 80 - t / 150)
        }
        XCTAssertEqual(book.discharge.estimatedWatts(capacityWh: 15), 3.6)
        XCTAssertNil(book.discharge.estimatedWatts(capacityWh: 0))
        read(310, nil, connected: false, level: 77)
        XCTAssertNil(book.discharge.estimatedWatts(capacityWh: 15))
        read(311, 5)
        XCTAssertFalse(book.isDischarging)
        XCTAssertEqual(book.discharge.seconds, 0)
        XCTAssertNil(book.current?.input.wattHours)
    }
}
