import XCTest
@testable import ToolboxCore

final class NetworkTests: XCTestCase {
    func testPhysicalOnlyAndActualElapsedTime() throws {
        var meter = NetworkMeter()
        XCTAssertNil(meter.read(["en0": .init(100, 50), "pdp_ip0": .init(80, 30),
                                 "utun1": .init(140, 80), "lo0": .init(10, 10)], at: 0))
        let result = try XCTUnwrap(meter.read(["en0": .init(250, 110), "pdp_ip0": .init(155, 45),
                                                "utun1": .init(365, 155), "lo0": .init(100, 100)], at: 1.5))
        XCTAssertEqual(result.download, 150)
        XCTAssertEqual(result.upload, 50)
    }

    func testChangedPathNeverUsesAnOldBaseline() throws {
        var meter = NetworkMeter()
        _ = meter.read(["en0": .init(80, 30)], at: 0)
        XCTAssertNil(meter.read(["pdp_ip0": .init(500, 80)], at: 1))
        let rate = try XCTUnwrap(meter.read(["en0": .init(8000, 7000), "pdp_ip0": .init(600, 90)], at: 2))
        XCTAssertEqual(rate.download, 100)
        XCTAssertEqual(rate.upload, 10)
        XCTAssertNil(meter.read(["en0": .init(9000, 7100, generation: 1)], at: 3))
        XCTAssertNil(meter.read([:], at: 4))
        XCTAssertNil(meter.read(["en0": .init(9200, 7150)], at: 5))
        meter.reset()
        XCTAssertNil(meter.read(["en0": .init(9300, 7200)], at: 6))
        XCTAssertNil(meter.read(["en0": .init(9500, 7300)], at: 18))
        XCTAssertEqual(meter.read(["en0": .init(9510, 7301)], at: 19)?.download, 10)
    }

    func testCounterWrapAndIndependentReset() throws {
        var meter = NetworkMeter()
        _ = meter.read(["en0": .init(UInt32.max - 9, 20), "pdp_ip0": .init(1_000_000, 30)], at: 0)
        let rate = try XCTUnwrap(meter.read(["en0": .init(15, 26), "pdp_ip0": .init(1, 2)], at: 1))
        XCTAssertEqual(rate.download, 25)
        XCTAssertEqual(rate.upload, 6)
        XCTAssertFalse(rate.alert)
    }

    func testBurstUsesRollingWindowAndCooldown() {
        var meter = NetworkMeter()
        for index in 0...11 {
            let rate = meter.read(["en0": .init(UInt32(index * 3_000_000), UInt32(index * 2_000_000))],
                                  at: Double(index))
            XCTAssertEqual(rate?.alert ?? false, index == 10)
        }
        meter.reset()
        for index in 0...20 {
            let rate = meter.read(["en0": .init(UInt32(index * 4_000_000), 0)], at: Double(index))
            XCTAssertFalse(rate?.alert ?? false)
        }
    }

    func testAlertCooldownSurvivesReconnect() {
        var meter = NetworkMeter()
        _ = meter.read(["en0": .init(0, 0)], at: 1)
        XCTAssertEqual(meter.read(["en0": .init(60_000_000, 0)], at: 2)?.alert, true)
        meter.reset()
        _ = meter.read(["en0": .init(0, 0)], at: 3)
        XCTAssertEqual(meter.read(["en0": .init(60_000_000, 0)], at: 4)?.alert, false)
        _ = meter.read(["en0": .init(0, 0)], at: 61)
        XCTAssertEqual(meter.read(["en0": .init(60_000_000, 0)], at: 62)?.alert, true)
    }

    func testSeparateExitChangesSurvivePersistence() throws {
        var history = NetworkExitHistory()
        let v4 = NetworkExit(.v4, ip: "192.0.2.1", place: "", carrier: "")
        let v6 = NetworkExit(.v6, ip: "2001:db8::1", place: "", carrier: "")
        history.add(v4)
        history.add(v6)
        history.add(v4)
        XCTAssertEqual(history.entries, [v6, v4])
        for i in 2...25 {
            history.add(NetworkExit(.v4, ip: "192.0.2.\(i)", place: "", carrier: ""))
        }
        XCTAssertEqual(history.entries.count, 20)
        let data = try JSONEncoder().encode(history)
        XCTAssertEqual(try JSONDecoder().decode(NetworkExitHistory.self, from: data), history)
    }

    func testProbeOverlapAndDisconnects() {
        let load = NetworkInterval(start: 1, end: 6)
        let probes: [NetworkInterval] = [.init(start: 0, end: 2), .init(start: 1, end: 3),
                                         .init(start: 3, end: 4), .init(start: 5, end: 7)]
        XCTAssertEqual(NetworkInterval.median(probes.filter(load.contains)), 1500)
        XCTAssertNil(NetworkInterval.median([]))
        var wifi = NetworkStability()
        for flag in [true, false, false, true, false] {
            wifi.pathChanged(available: flag)
        }
        XCTAssertEqual(wifi.disconnections, 2)
    }
}
