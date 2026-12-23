import Foundation
import XCTest
@testable import ToolboxCore

final class HistoryCompatibilityTests: XCTestCase {
    private let epoch = Date(timeIntervalSinceReferenceDate: 50_000)

    private func session() throws -> ChargeEntry {
        var book = HistoryBook()
        for (index, power) in [20.0, 5.0, 10.0].enumerated() {
            book.record(at: epoch.addingTimeInterval(Double(index)), connected: true, watts: power,
                        temperature: 32, identity: "A", adapterKey: nil)
        }
        book.record(at: epoch.addingTimeInterval(3), connected: false, watts: nil,
                    temperature: nil, identity: nil, adapterKey: nil)
        return try XCTUnwrap(book.archive.first)
    }

    private func fields(_ entry: ChargeEntry) throws -> [String: Any] {
        let encoded = try PropertyListEncoder().encode(entry)
        let plist = try PropertyListSerialization.propertyList(from: encoded, format: nil)
        return try XCTUnwrap(plist as? [String: Any])
    }

    private func legacy() throws -> ChargeEntry {
        var row = try fields(session())
        row["note"] = "旧记录"
        row["initialLevel"] = 70
        row["finalLevel"] = 65
        row["initialLevelSource"] = "registry"
        row["finalLevelSource"] = "powerd"
        row["initialMatches"] = ["registry", "device"]
        row["finalMatches"] = ["powerd", "device"]
        row["delayedLevelStart"] = epoch.addingTimeInterval(1)
        var events = try XCTUnwrap(row["events"] as? [[String: Any]])
        events.insert(["id": UUID().uuidString, "kind": "插电时电量下降", "time": epoch,
                       "previous": 70.0, "value": 65.0, "levelSource": "device"], at: 1)
        row["events"] = events
        row["eventCount"] = events.count
        let encoded = try PropertyListSerialization.data(fromPropertyList: row, format: .binary, options: 0)
        return try PropertyListDecoder().decode(ChargeEntry.self, from: encoded)
    }

    func testNewArchiveDoesNotWriteAnyChargePercentage() throws {
        let entry = try session()
        let raw = try fields(entry)
        XCTAssertEqual(entry.eventCount, 2)
        XCTAssertEqual(entry.events.map(\.kind), [.powerDrop, .disconnect])
        for key in ["initialLevel", "finalLevel", "initialLevelSource", "finalLevelSource",
                    "initialMatches", "finalMatches", "delayedLevelStart"] {
            XCTAssertNil(raw[key], key)
        }
        let events = try XCTUnwrap(raw["events"] as? [[String: Any]])
        XCTAssertFalse(events.contains { $0["levelSource"] != nil })
    }

    func testOldEventsHiddenWithoutOverwritingPriorDataOnSave() throws {
        let old = try legacy()
        var book = HistoryBook(saved: [old])
        book.annotate(id: old.id, note: "书房", cable: "长线", load: .light)
        let entry = try XCTUnwrap(book.archive.first)
        XCTAssertEqual(entry.title, "手动备注 · 书房")
        XCTAssertEqual(entry.input.mean, 10)
        XCTAssertEqual(entry.input.peak, 20)
        XCTAssertEqual(entry.initialTemperature, 32)
        XCTAssertEqual(entry.events.map(\.kind), [.powerDrop, .disconnect])
        XCTAssertEqual(entry.eventCount, 2)
        let restored = try fields(entry)
        XCTAssertEqual(restored["initialLevel"] as? Int, 70)
        XCTAssertEqual(restored["eventCount"] as? Int, 3)
        let events = try XCTUnwrap(restored["events"] as? [[String: Any]])
        XCTAssertEqual(events.count, 3)
        XCTAssertEqual(events[1]["levelSource"] as? String, "device")
    }

    func testComparisonUsesSamePublicConditionsAcrossVersions() throws {
        let old = try legacy()
        var new = try session()
        new.note = "新记录"
        let result = try XCTUnwrap(ChargeMatch.ranked(for: old, among: [new], mode: .charger).first)
        XCTAssertFalse(result.differences.contains { $0.contains("电量") })
        XCTAssertTrue(result.differences.contains("有效采样不足一分钟"))
        XCTAssertTrue(result.differences.contains("使用负载未知"))
    }

    func testNewEventsRetainTotalCountAfterDetailLimit() throws {
        var entry = try session()
        for n in 0..<115 { entry.record(.powerDrop, at: epoch.addingTimeInterval(Double(n))) }
        XCTAssertEqual(entry.events.count, 100)
        XCTAssertEqual(entry.eventCount, 117)
        entry.record(.levelDrop, at: epoch)
        XCTAssertEqual(entry.eventCount, 117)
        XCTAssertEqual(entry.events.last?.kind, .powerDrop)
    }
}
