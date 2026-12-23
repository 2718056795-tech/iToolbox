import Foundation
import XCTest
@testable import ToolboxCore

final class BatteryHistoryTests: XCTestCase {
    private func session(_ levels: [(Int?, BatteryLevel.Source?)], model: String = "A") throws -> ChargeEntry {
        var book = HistoryBook()
        for (index, sample) in levels.enumerated() {
            book.record(at: Date(timeIntervalSinceReferenceDate: Double(index)), connected: true,
                        percent: sample.0, watts: 10, temperature: 25, identity: model,
                        adapterKey: model, levelSource: sample.1)
        }
        XCTAssertTrue(book.archive.isEmpty)
        let entry = try XCTUnwrap(book.current)
        XCTAssertEqual(entry.input.seconds, Double(levels.count - 1))
        XCTAssertEqual(entry.input.mean, 10)
        return entry
    }

    func testSourceChangesDoNotInventDropsOrSplitPower() throws {
        let mixed = try session([(70, .device), (68, .registry)])
        XCTAssertTrue(mixed.events.isEmpty)
        XCTAssertTrue(mixed.levelSourceChanged)
        XCTAssertNil(mixed.gain)
        let restored = try session([(68, .registry), (70, .powerd), (69, .registry)])
        XCTAssertEqual(restored.gain, 1)
        XCTAssertFalse(restored.approximateLevels)
        XCTAssertTrue(restored.events.isEmpty)
        let drop = try session([(70, .device), (68, .registry), (67, .registry)])
        XCTAssertNil(drop.gain)
        XCTAssertEqual(drop.events.map(\.kind), [.levelDrop])
        XCTAssertEqual(drop.events.first?.previous, 68)
        XCTAssertEqual(drop.events.first?.levelSource, .registry)
    }

    func testMissingMeasurementsNeverBecomeAssumedEndpoints() throws {
        let pending = try session([(nil, nil), (68, .registry)])
        XCTAssertNotNil(pending.delayedLevelStart)
        XCTAssertNil(pending.gain)
        let missing = try session([(68, .registry), (101, .registry)])
        XCTAssertNil(missing.gain)
        XCTAssertNil(missing.finalBattery)
        XCTAssertNil(missing.finalLevelSource)
        let restored = try session([(nil, nil), (68, .registry), (nil, nil), (67, .registry)])
        XCTAssertEqual(restored.gain, -1)
        XCTAssertTrue(restored.events.isEmpty)
        XCTAssertEqual(restored.delayedLevelStart, Date(timeIntervalSinceReferenceDate: 1))
    }

    func testOnlyCompareMatchingSourcesAndWarnOnRoundedLevels() throws {
        let base = try session([(70, .powerd), (75, .powerd)])
        func differences(_ samples: [(Int?, BatteryLevel.Source?)]) throws -> [String] {
            let other = try session(samples, model: "B")
            return try XCTUnwrap(ChargeMatch.ranked(for: base, among: [other], mode: .charger).first).differences
        }
        for samples: [(Int?, BatteryLevel.Source?)] in [
            [(40, .registry), (41, .registry)], [(40, .powerd), (41, .registry)],
            [(40, .device), (41, .device)]
        ] {
            let reasons = try differences(samples)
            XCTAssertTrue(reasons.contains("电量来源不同，未比较"))
            XCTAssertFalse(reasons.contains("电量差异较大"))
        }
        let comparable = try differences([(40, .powerd), (41, .powerd)])
        XCTAssertTrue(comparable.contains("电量为约数"))
        XCTAssertTrue(comparable.contains("电量差异较大"))
        XCTAssertTrue(try differences([(nil, nil), (40, .powerd), (41, .powerd)]).contains("缺少起始电量"))
    }

    func testLegacyAndNewArchivesDecodeWithoutChangingMeasurements() throws {
        let old = try session([(70, nil), (65, nil)])
        let new = try session([(70, .device), (68, .registry)])
        let encoder = PropertyListEncoder()
        let oldBytes = try encoder.encode(old)
        XCTAssertNil(oldBytes.range(of: Data("LevelSource".utf8)))
        let decoded = try PropertyListDecoder().decode([ChargeEntry].self, from: encoder.encode([old, new]))
        XCTAssertEqual(decoded[0].gain, -5)
        XCTAssertTrue(decoded[0].approximateLevels)
        XCTAssertEqual(decoded[0].events.map(\.kind), [.levelDrop])
        XCTAssertEqual(decoded[1].initialLevelSource, .device)
        XCTAssertEqual(decoded[1].finalLevelSource, .registry)
        XCTAssertNil(decoded[1].gain)
    }
}
