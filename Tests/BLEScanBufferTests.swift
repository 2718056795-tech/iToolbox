import XCTest
@testable import ToolboxCore

final class BLEScanBufferTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    func testIdleTicksAndUnchangedAdvertisementsDoNotPublish() throws {
        var buffer = BLEScanBuffer()
        let id = UUID()
        XCTAssertNil(buffer.takeSnapshot())
        buffer.receive(id: id, name: nil, rssi: 127, at: start)
        let device = try XCTUnwrap(buffer.takeSnapshot()?.devices.first)
        XCTAssertEqual(device.name, "未命名设备")
        XCTAssertTrue(device.samples.isEmpty)
        for _ in 0..<60 { XCTAssertNil(buffer.takeSnapshot()) }

        for value in [127, -128, 21] {
            buffer.receive(id: id, name: "", rssi: value, at: start)
            XCTAssertNil(buffer.takeSnapshot())
        }
        buffer.receive(id: id, name: "手环", rssi: 127, at: start)
        XCTAssertEqual(buffer.takeSnapshot()?.devices.first?.name, "手环")
        buffer.receive(id: id, name: "手环", rssi: 127, at: start)
        XCTAssertNil(buffer.takeSnapshot())
        buffer.receive(id: id, name: "手表", rssi: 127, at: start)
        buffer.receive(id: id, name: "手环", rssi: 127, at: start)
        XCTAssertNil(buffer.takeSnapshot())
    }

    func testStopDrainsLastValidReadingBeforeNextTickOnlyOnce() throws {
        var buffer = BLEScanBuffer()
        let id = UUID()
        buffer.receive(id: id, name: "耳机", rssi: -70, at: start)
        let first = try XCTUnwrap(buffer.takeSnapshot())
        buffer.receive(id: id, name: nil, rssi: -70, at: start)
        XCTAssertNil(buffer.takeSnapshot())

        let last = start.addingTimeInterval(0.75)
        buffer.receive(id: id, name: nil, rssi: -63, at: start.addingTimeInterval(0.25))
        buffer.receive(id: id, name: "", rssi: -60, at: last)
        buffer.receive(id: id, name: "耳机盒", rssi: 127, at: start.addingTimeInterval(0.9))
        let final = try XCTUnwrap(buffer.takeSnapshot()?.devices.first)
        XCTAssertEqual(first.devices.first?.samples.last?.rssi, -70)
        XCTAssertEqual(final.name, "耳机盒")
        XCTAssertEqual(final.samples.map(\.rssi), [-60])
        XCTAssertEqual(final.samples.last?.time, last)
        XCTAssertNil(buffer.takeSnapshot())
    }

    func testExactFiveSecondGapStaysConnectedAndOnlyLastSixtySamplesRemain() throws {
        var buffer = BLEScanBuffer()
        let id = UUID()
        buffer.receive(id: id, name: nil, rssi: -127, at: start)
        buffer.receive(id: id, name: nil, rssi: 20, at: start.addingTimeInterval(5))
        buffer.receive(id: id, name: nil, rssi: 127, at: start.addingTimeInterval(8))
        buffer.receive(id: id, name: nil, rssi: 20, at: start.addingTimeInterval(10.25))
        let samples = try XCTUnwrap(buffer.takeSnapshot()?.devices.first?.samples)
        XCTAssertEqual(samples.map(\.rssi), [-127, 20, 20])
        XCTAssertEqual(samples.map(\.segment), [0, 0, 1])
        for second in 11...70 {
            buffer.receive(id: id, name: nil, rssi: 20, at: start.addingTimeInterval(Double(second)))
        }
        let retained = try XCTUnwrap(buffer.takeSnapshot()?.devices.first?.samples)
        XCTAssertEqual(retained.count, 60)
        XCTAssertEqual(retained.first?.time, start.addingTimeInterval(11))
        XCTAssertEqual(retained.last?.time, start.addingTimeInterval(70))
    }

    func testOnlyFirstIgnoredDeviceChangesHeaderAndKnownDevicesStillUpdate() throws {
        var buffer = BLEScanBuffer()
        let ids = (0..<200).map { _ in UUID() }
        for id in ids { buffer.receive(id: id, name: nil, rssi: 127, at: start) }
        let full = try XCTUnwrap(buffer.takeSnapshot())
        XCTAssertFalse(full.isTruncated)
        XCTAssertEqual(full.devices.map(\.id), ids)
        XCTAssertEqual(full.devices.map(\.number), Array(1...200))

        let ignored = UUID()
        buffer.receive(id: ignored, name: "耳机", rssi: -50, at: start)
        let capped = try XCTUnwrap(buffer.takeSnapshot())
        XCTAssertTrue(capped.isTruncated)
        XCTAssertEqual(capped.devices, full.devices)
        for id in [ignored, UUID()] {
            buffer.receive(id: id, name: nil, rssi: -45, at: start)
            XCTAssertNil(buffer.takeSnapshot())
        }
        buffer.receive(id: ids[199], name: nil, rssi: -55, at: start)
        let updated = try XCTUnwrap(buffer.takeSnapshot())
        XCTAssertTrue(updated.isTruncated)
        XCTAssertEqual(updated.devices.map(\.id), ids)
        XCTAssertEqual(updated.devices.last?.samples.last?.rssi, -55)

        buffer.reset()
        XCTAssertEqual(buffer.takeSnapshot(), BLEScanBuffer.Snapshot())
        buffer.reset()
        XCTAssertNil(buffer.takeSnapshot())
        buffer.receive(id: ignored, name: nil, rssi: 127, at: start)
        let restarted = try XCTUnwrap(buffer.takeSnapshot())
        XCTAssertFalse(restarted.isTruncated)
        XCTAssertEqual(restarted.devices.map(\.number), [1])
        XCTAssertEqual(restarted.devices.first?.id, ignored)
        XCTAssertEqual(restarted.devices.first?.name, "未命名设备")
    }

    func testOverflowBeforeFirstTickAndResetWithUnpublishedChanges() throws {
        var buffer = BLEScanBuffer()
        for _ in 0..<200 { buffer.receive(id: UUID(), name: nil, rssi: 127, at: start) }
        func ignoredName() -> String? { XCTFail("Ignored device name was requested"); return nil }
        buffer.receive(id: UUID(), name: ignoredName(), rssi: -45, at: start)
        let frame = try XCTUnwrap(buffer.takeSnapshot())
        XCTAssertEqual(frame.devices.count, 200)
        XCTAssertTrue(frame.isTruncated)
        XCTAssertNil(buffer.takeSnapshot())

        buffer.reset()
        XCTAssertEqual(buffer.takeSnapshot(), BLEScanBuffer.Snapshot())
        buffer.receive(id: UUID(), name: nil, rssi: -70, at: start)
        buffer.reset()
        XCTAssertNil(buffer.takeSnapshot())
    }
}
