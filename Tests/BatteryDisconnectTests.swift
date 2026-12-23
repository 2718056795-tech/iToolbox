import XCTest
@testable import ToolboxCore

final class BatteryDisconnectTests: XCTestCase {
    private let recent = BatteryLevel(percent: 68, source: .registry)
    private let fallback = BatteryLevel(percent: 70, source: .device)

    func testUnplugKeepsFinerLevelButClearsPower() {
        let level = BatteryLevel.onDisconnect(previous: recent, age: .milliseconds(950), device: 0.70)
        let unplugged = PowerReading(externalConnected: false, level: level)
        XCTAssertEqual(unplugged.level, recent)
        XCTAssertEqual(unplugged.level?.text, "68%")
        XCTAssertNil(unplugged.watts)
        XCTAssertEqual(unplugged.externalConnected, false)
    }

    func testStaleMissingAndInvalidSamplesFallBackToDevice() {
        for age: Duration? in [nil, .milliseconds(-1), .milliseconds(2001)] {
            XCTAssertEqual(BatteryLevel.onDisconnect(previous: recent, age: age, device: 0.70), fallback)
        }
        for old: BatteryLevel? in [nil, .init(percent: -1, source: .registry),
                                  .init(percent: Int.max, source: .registry),
                                  .init(percent: 70, source: .powerd)] {
            XCTAssertEqual(BatteryLevel.onDisconnect(previous: old, age: .seconds(1), device: 0.70), fallback)
        }
        for device: Float in [-1, 1.1, .nan, .infinity] {
            XCTAssertNil(BatteryLevel.onDisconnect(previous: recent, age: .zero, device: device))
        }
    }

    func testNewDetailedOrDifferentBandWinsEvenWhenPreviousIsFresh() {
        for value in [65, 69, 71, 75] {
            let device = BatteryLevel(percent: value, source: .device)
            XCTAssertEqual(BatteryLevel.onDisconnect(previous: recent, age: .zero, device: Float(value) / 100), device)
        }
    }

    func testRoundedBandEdgesIncludeMinimumAndFullCharge() {
        for (percent, rounded) in [(2, 1), (3, 5), (67, 65), (68, 70), (72, 70), (73, 75), (98, 100)] {
            let old = BatteryLevel(percent: percent, source: .powerd)
            XCTAssertEqual(BatteryLevel.onDisconnect(previous: old, age: .seconds(2),
                                                      device: Float(rounded) / 100), old)
        }
        let three = BatteryLevel(percent: 3, source: .powerd)
        XCTAssertEqual(BatteryLevel.onDisconnect(previous: three, age: .zero, device: 0.01),
                       BatteryLevel(percent: 1, source: .device))
    }
}
