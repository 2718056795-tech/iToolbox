import Foundation
import XCTest
@testable import ToolboxCore

final class PathResistanceTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    private func sample(_ amps: Double, volts: Double? = nil, name: String = "A",
                        millivolts: Int = 9000, milliamps: Int = 3000,
                        wireless: Bool = false) -> PowerReading {
        let details: [String: Any] = ["Name": name, "Voltage": millivolts,
                                      "Current": milliamps, "IsWireless": wireless]
        let v = volts ?? 9.1 - amps * 0.12
        let sensors: [PowerSensor] = [
            .init(key: wireless ? "VQ1u" : "VQ0u", name: "", kind: .voltage, value: v),
            .init(key: wireless ? "IQ1u" : "IQ0u", name: "", kind: .current, value: amps)
        ]
        return PowerReading(externalConnected: true, details: details, sensors: sensors)
    }

    private func feed(_ meter: inout PathResistanceMeter, _ seconds: ClosedRange<Int>) {
        for t in seconds {
            // An intentionally wrong slope during the first five ticks must be discarded.
            let reading = t < 5 ? sample(1, volts: 5) : sample(0.5 + Double(t - 5) / 20)
            meter.record(reading, at: start.addingTimeInterval(Double(t)))
        }
    }

    func testFitNeedsSettlingAndEnoughDistinctReadings() throws {
        var meter = PathResistanceMeter()
        feed(&meter, 0...27)
        XCTAssertNil(meter.estimate)
        feed(&meter, 28...28)
        let estimate = try XCTUnwrap(meter.estimate)
        XCTAssertEqual(estimate.sampleCount, 24)
        XCTAssertEqual(estimate.milliohms, 120, accuracy: 1e-8)
        XCTAssertEqual(estimate.fitQuality, 1, accuracy: 1e-10)
        XCTAssertEqual(estimate.currentSpread, 1.15, accuracy: 1e-10)
        for t in 29...60 {
            meter.record(sample(1.65), at: start.addingTimeInterval(Double(t)))
        }
        XCTAssertEqual(meter.estimate, estimate)
        meter.reset()
        XCTAssertNil(meter.estimate)
    }

    func testNoFitForWeakExcitationOrImpossibleSlope() {
        for mode in 0...3 {
            var meter = PathResistanceMeter()
            for t in 0...50 {
                let step = Double(t) / 100
                let reading: PowerReading
                switch mode {
                case 0: reading = sample(1 + step / 4) // insufficient current range
                case 1: reading = sample(1 + step, volts: 8 + step)
                case 2: reading = sample(1 + step, volts: 9 - 6 * step)
                default: reading = sample(1 + step, volts: 8.8)
                }
                meter.record(reading, at: start.addingTimeInterval(Double(t)))
            }
            XCTAssertNil(meter.estimate)
        }
    }

    func testChangingPathOrMissingReadingStartsFresh() {
        var original = PathResistanceMeter()
        feed(&original, 0...28)
        XCTAssertNotNil(original.estimate)
        let invalid: [PowerReading] = [
            sample(1, name: "B"), sample(1, millivolts: 5000), sample(1, milliamps: 2000),
            sample(1, wireless: true), sample(1, millivolts: 0), sample(.nan),
            sample(1, volts: .infinity), PowerReading(externalConnected: false)
        ]
        for reading in invalid {
            var meter = original
            meter.record(reading, at: start.addingTimeInterval(29))
            XCTAssertNil(meter.estimate)
            feed(&meter, 30...53)
            XCTAssertNil(meter.estimate)
        }
        for t in [27.0, 28.0, 32.0] {
            var meter = original
            meter.record(sample(2), at: start.addingTimeInterval(t))
            XCTAssertNil(meter.estimate)
        }
    }

    func testNoiseReducesQualityAndLowCurrentIsNotFitted() throws {
        var meter = PathResistanceMeter()
        for t in 0...28 {
            let amps = 0.4 + Double(t) / 20
            let noise = t.isMultiple(of: 2) ? 0.015 : -0.015
            let reading = sample(amps, volts: 9.1 - amps * 0.12 + noise)
            meter.record(reading, at: start.addingTimeInterval(Double(t)))
        }
        let estimate = try XCTUnwrap(meter.estimate)
        XCTAssertGreaterThan(estimate.fitQuality, 0.8)
        XCTAssertLessThan(estimate.fitQuality, 1)
        meter.record(sample(0.10), at: start.addingTimeInterval(29))
        XCTAssertNil(meter.estimate)
        meter.record(sample(2.1), at: start.addingTimeInterval(30))
        XCTAssertEqual(meter.estimate?.sampleCount, 25)
    }
}
