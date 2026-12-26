import XCTest
@testable import ToolboxCore

final class HardwareWindowTests: XCTestCase {
    private let origin = Date(timeIntervalSinceReferenceDate: 123_456)

    func testScrubberUsesEveryRecordedPositionEvenDuringTheFirstSeconds() throws {
        var window = HardwareWindow()
        XCTAssertNil(window.selectedIndex(at: nil))
        for i in 0...10 {
            window.record(at: origin.addingTimeInterval(Double(i)), temperature: 30, watts: Double(i))
        }
        for i in 0...10 {
            let position = window.scrubPosition(i)
            XCTAssertEqual(window.selectedIndex(at: position), i)
            XCTAssertEqual(window.selected(at: position)?.watts, Double(i))
        }
        XCTAssertNil(window.scrubPosition(10), "the last step follows incoming measurements")
        let cursor = try XCTUnwrap(window.scrubPosition(5))
        window.pause()
        window.record(at: origin.addingTimeInterval(8_000), temperature: 31, watts: nil)
        XCTAssertEqual(window.selectedIndex(at: cursor), 5)
        XCTAssertEqual(window.selected(at: cursor)?.date, origin.addingTimeInterval(5))
        XCTAssertEqual(window.selectedIndex(at: nil), 11)
        XCTAssertNil(window.selected(at: nil)?.watts)
    }

    func testPauseJoinsValidSamplesAndRetainsTheirRealTimestamps() throws {
        var window = HardwareWindow()
        window.record(at: origin, temperature: 27, watts: 10)
        let before = window.end
        window.pause()
        XCTAssertTrue(window.paused)
        XCTAssertEqual(window.end, before)
        let after = origin.addingTimeInterval(86_400)
        window.record(at: after, temperature: 29, watts: 12)
        XCTAssertEqual(window.end.timeIntervalSince(before), 1)
        XCTAssertEqual(window.resumes, [window.end])
        XCTAssertEqual(window.selected(at: before)?.date, origin)
        XCTAssertEqual(window.selected(at: nil)?.date, after)
        XCTAssertEqual(window.temperature.points.map(\.value), [27, 29])
        XCTAssertEqual(window.power.points.map(\.value), [10, 12])
        XCTAssertEqual(Set(window.temperature.points.map(\.segment)).count, 1)
        XCTAssertEqual(Set(window.power.points.map(\.segment)).count, 1)
        XCTAssertFalse(window.paused)
    }

    func testCacheReopensPausedAndAppendsOnlyFreshReadings() throws {
        var initial = HardwareWindow()
        initial.record(at: origin, temperature: 24, watts: nil)
        initial.record(at: origin.addingTimeInterval(2), temperature: 25, watts: 10)
        let restored = try XCTUnwrap(initial.snapshot())
        var window = HardwareWindow(saved: restored)
        XCTAssertTrue(window.paused)
        XCTAssertEqual(window.samples, initial.samples)
        XCTAssertEqual(window.power.points.map(\.value), [10])
        window.record(at: origin.addingTimeInterval(3), temperature: 27, watts: 11)
        XCTAssertEqual(window.power.points.map(\.value), [10, 11])
        XCTAssertEqual(window.resumes, [window.end])
        XCTAssertEqual(window.selected(at: window.end.addingTimeInterval(-1.1))?.temperature, 25)
    }

    func testPowerChartContinuesAfterRelaunchWithoutFillingTheWallClockGap() throws {
        var initial = HardwareWindow()
        initial.record(at: origin, temperature: nil, watts: 7)
        initial.record(at: origin.addingTimeInterval(1), temperature: nil, watts: 8)
        initial.pause()
        var restored = HardwareWindow(saved: try XCTUnwrap(initial.snapshot()))
        XCTAssertTrue(restored.paused)
        let previous = try XCTUnwrap(restored.power.points.last)
        let now = origin.addingTimeInterval(3600)
        restored.record(at: now, temperature: nil, watts: 10)
        let current = try XCTUnwrap(restored.power.points.last)
        XCTAssertEqual(current.time.timeIntervalSince(previous.time), 1)
        XCTAssertEqual(current.segment, previous.segment)
        XCTAssertEqual(restored.power.points.map(\.value), [7, 8, 10])
        XCTAssertEqual(restored.resumes, [current.time])
        XCTAssertEqual(restored.selected(at: current.time)?.date, now)
        restored.record(at: now.addingTimeInterval(1), temperature: nil, watts: 12, powerBreak: true)
        XCTAssertNotEqual(restored.power.points.last?.segment, current.segment)
    }

    func testMissingReadingsPauseButDisconnectionStillBreaksPower() throws {
        var window = HardwareWindow()
        window.record(at: origin, temperature: 25, watts: 5)
        window.record(at: origin.addingTimeInterval(1), temperature: .nan, watts: .infinity)
        XCTAssertTrue(window.paused)
        XCTAssertEqual(window.samples.count, 1)
        window.disconnect()
        window = HardwareWindow(saved: try XCTUnwrap(window.snapshot()))
        window.record(at: origin.addingTimeInterval(120), temperature: 27, watts: 8)
        XCTAssertEqual(window.samples.count, 2)
        XCTAssertEqual(Set(window.temperature.points.map(\.segment)).count, 1)
        XCTAssertEqual(Set(window.power.points.map(\.segment)).count, 2)
        window.record(at: origin.addingTimeInterval(121), temperature: 28, watts: nil)
        XCTAssertNil(window.selected(at: nil)?.watts)
        XCTAssertEqual(window.power.points.count, 2)
        window.record(at: origin.addingTimeInterval(122), temperature: 28, watts: 9)
        XCTAssertEqual(Set(window.power.points.map(\.segment)).count, 3)
    }

    func testMissedPauseAndClockChangesDoNotEraseEarlierSamples() {
        var window = HardwareWindow()
        window.record(at: origin, temperature: 26, watts: nil)
        window.record(at: origin.addingTimeInterval(9), temperature: 27, watts: nil)
        window.record(at: origin.addingTimeInterval(-90), temperature: 24, watts: nil)
        XCTAssertEqual(window.resumes.count, 2)
        XCTAssertEqual(window.samples.count, 3)
        XCTAssertEqual(window.samples.last?.date, origin.addingTimeInterval(-90))
        XCTAssertTrue(window.power.points.isEmpty)
        XCTAssertEqual(window.temperature.points.map(\.value), [26, 27, 24])
    }

    func testBoundedWindowAndBackup() throws {
        var window = HardwareWindow()
        for index in 0...610 {
            window.record(at: origin.addingTimeInterval(Double(index)), temperature: 27, watts: 10)
        }
        XCTAssertEqual(window.samples.count, 301)
        XCTAssertEqual(window.samples.first?.position, window.start)
        XCTAssertEqual(window.temperature.points.count, 301)
        XCTAssertEqual(window.power.points.count, 301)
        let data = try XCTUnwrap(window.snapshot())
        let loaded = HardwareWindow(saved: data)
        XCTAssertEqual(loaded.samples.map(\.date), window.samples.map(\.date))
        XCTAssertEqual(loaded.samples.count, 301)
        XCTAssertTrue(HardwareWindow(saved: Data("broken".utf8)).samples.isEmpty)
        XCTAssertTrue(HardwareWindow(saved: Data(repeating: 0, count: 131_073)).samples.isEmpty)
    }
}
