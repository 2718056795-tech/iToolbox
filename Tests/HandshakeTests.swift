import XCTest
@testable import ToolboxCore

final class HandshakeTests: XCTestCase {
    func testPhysicalPortDoesNotImplyAdapterSource() {
        let wired = PowerReading(details: ["IsWireless": false, "Voltage": 9000, "Current": 3000])
        XCTAssertEqual(wired.transport(deviceIdentifier: "iPhone16,2"), "USB-C")
        XCTAssertEqual(wired.transport(deviceIdentifier: "iPhone15,3"), "Lightning")
        XCTAssertEqual(wired.transport(deviceIdentifier: "iPhone15,4"), "USB-C")
        XCTAssertEqual(wired.transport(deviceIdentifier: "unknown"), "有线")
        XCTAssertNil(wired.adapterSource)
        XCTAssertNil(wired.identity)
        XCTAssertEqual(wired.contractLabel, "9.0 V × 3.00 A")
    }

    func testWirelessAndMissingContract() {
        let pad = PowerReading(details: ["IsWireless": true, "AdapterVoltage": 6800, "Current": 661])
        XCTAssertEqual(pad.contractLabel, "6.8 V × 0.661 A")
        XCTAssertEqual(pad.transport(deviceIdentifier: "iPhone16,2"), "无线")
        XCTAssertNil(PowerReading().contractLabel)
        XCTAssertNil(PowerReading().transport(deviceIdentifier: "iPhone16,2"))
    }
}
