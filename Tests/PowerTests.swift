import XCTest
@testable import ToolboxCore

final class PowerTests: XCTestCase {
    private let menu = [
        ["Index": 1, "MaxVoltage": 5_000, "MaxCurrent": 3_000],
        ["Index": 2, "MaxVoltage": 9_000, "MaxCurrent": 3_000],
        ["Index": 3, "MaxVoltage": 15_000, "MaxCurrent": 2_000]
    ]
    private let cable: [PowerSensor] = [
        .init(key: "VQ0u", name: "", kind: .voltage, value: 9),
        .init(key: "IQ0u", name: "", kind: .current, value: 2.6)
    ]

    func testInputIsIndependentOfNegotiationAndPublishedProfiles() throws {
        let details: [String: Any] = ["UsbHvcMenu": menu, "UsbHvcHvcIndex": 2,
                                      "Voltage": 9000, "Current": 3000, "Watts": 88]
        let result = PowerReading(externalConnected: true, details: details, sensors: cable)
        XCTAssertEqual(result.connection, "有线")
        XCTAssertNil(result.identity)
        XCTAssertEqual(result.volts, 9)
        XCTAssertEqual(result.amps, 2.6)
        XCTAssertEqual(try XCTUnwrap(result.watts), 23.4, accuracy: 1e-8)
        XCTAssertEqual(result.selected?.index, 2)
        XCTAssertEqual(result.selected?.volts, 9)
        XCTAssertEqual(result.selected?.amps, 3)
        XCTAssertEqual(result.negotiatedWatts, 27)
        XCTAssertEqual(result.advertisedWatts, 30)
    }

    func testNoSubstitutionWhenCurrentMissing() {
        let result = PowerReading(externalConnected: true,
                                  details: ["IsWireless": true, "AdapterVoltage": 6800, "Current": 661],
                                  sensors: cable + [.init(key: "VQ1u", name: "", kind: .voltage, value: 6.5)])
        XCTAssertEqual(result.connection, "无线")
        XCTAssertEqual(result.volts, 6.5)
        XCTAssertNil(result.amps)
        XCTAssertNil(result.watts)
        XCTAssertNil(result.advertisedWatts)
        XCTAssertNil(result.selected?.index)
        XCTAssertEqual(result.negotiatedWatts ?? 0, 4.4948, accuracy: 1e-8)
    }

    func testInvalidAndMissingFieldsRemainUnknown() {
        let invalid: [Any] = [
            ["MaxVoltage": 65535, "MaxCurrent": 65535],
            ["MaxVoltage": 5000, "MaxCurrent": false],
            ["MaxVoltage": 5000, "MaxCurrent": -1],
            ["MaxCurrent": 1000],
            "invalid", NSNull(), menu[0]
        ]
        let result = PowerReading(details: ["UsbHvcMenu": invalid, "Manufacturer": "  Unknown  ", "Model": 13,
                                            "UsbHvcHvcIndex": 0, "Name": "USB PD", "Watts": 20],
                                  sensors: [.init(key: "VQ0u", name: "", kind: .voltage, value: .infinity),
                                            .init(key: "IQ0u", name: "", kind: .current, value: .nan)])
        XCTAssertEqual(result.profiles.count, 1)
        XCTAssertEqual(result.advertisedWatts, 15)
        XCTAssertNil(result.identity)
        XCTAssertNil(result.connection)
        XCTAssertNil(result.watts)
        XCTAssertNil(result.negotiatedWatts)
        XCTAssertNil(PowerReading().advertisedWatts)
        XCTAssertNil(PowerReading().adapterKey)
    }

    func testRepeatedReconnectClearsIdentityAndIgnoresStaleRails() {
        let details: [String: Any] = ["Manufacturer": "Fixture", "Model": "M1", "UsbHvcMenu": menu]
        var reading = PowerReading()
        for _ in 0..<3 {
            reading = PowerReading(externalConnected: true, details: details, sensors: cable)
            XCTAssertEqual(reading.identity, "Fixture · M1")
            let key = reading.adapterKey
            reading = PowerReading(externalConnected: false, details: details, sensors: cable)
            XCTAssertNil(reading.adapterKey)
            XCTAssertNil(reading.identity)
            XCTAssertNil(reading.advertisedWatts)
            XCTAssertNil(reading.watts)
            reading = PowerReading(externalConnected: true, details: ["UsbHvcMenu": menu])
            XCTAssertNotEqual(reading.adapterKey, key)
            XCTAssertNil(reading.identity)
            XCTAssertEqual(reading.profiles.count, 3)
        }
    }

    func testNegotiatingAnotherProfileDoesNotChangeAdapterKey() {
        let a = PowerReading(details: ["UsbHvcMenu": menu, "UsbHvcHvcIndex": 1])
        let b = PowerReading(details: ["UsbHvcMenu": Array(menu.reversed()), "UsbHvcHvcIndex": 2])
        XCTAssertNotEqual(a.selected, b.selected)
        XCTAssertNil(a.negotiatedWatts)
        XCTAssertNil(b.negotiatedWatts)
        XCTAssertEqual(a.adapterKey, b.adapterKey)
    }

    func testTemperatureAndDuplicateServiceFiltering() throws {
        let sensors: [PowerSensor] = [
            .init(key: "IQ0u", name: "", kind: .current, value: 2.4),
            .init(key: "TG0B", name: "gas gauge battery", kind: .temperature, value: 30),
            .init(key: "TG0B", name: "gas gauge battery", kind: .temperature, value: 32),
            .init(key: "TG0C", name: "gas gauge battery", kind: .temperature, value: 37),
            .init(key: "", name: "PMU tcal", kind: .temperature, value: 54),
            .init(key: "", name: "PMU tdie1", kind: .temperature, value: 38),
            .init(key: "", name: "Charger TQ0d", kind: .temperature, value: 97.5),
            .init(key: "", name: "Camera", kind: .temperature, value: 0)
        ]
        let result = PowerReading(sensors: sensors + cable)
        XCTAssertEqual(try XCTUnwrap(result.watts), 22.5, accuracy: 1e-8)
        XCTAssertEqual(result.temperatures, ["电池": 34, "芯片": 38])
        XCTAssertEqual(result.batteryCelsius, 34)
    }

    func testRequestCanBeLowerThanSelectedProfile() {
        let r = PowerReading(details: ["UsbHvcMenu": menu, "UsbHvcHvcIndex": 2,
                                      "Voltage": 9000, "Current": 2000])
        XCTAssertEqual(r.negotiatedWatts, 18)
        XCTAssertEqual(r.selected?.watts, 27)
        XCTAssertEqual(r.advertisedWatts, 30)
        XCTAssertNil(r.watts)
    }

    func testUnknownIdentityAndAlternativeVoltage() {
        for missing in ["65535", "0xFFFF", "0x0000", "-1", " (null) "] {
            let r = PowerReading(details: ["Manufacturer": "Fixture", "Model": missing,
                                          "Voltage": 65535, "AdapterVoltage": 6800, "Current": 661])
            XCTAssertNil(r.identity)
            XCTAssertEqual(r.negotiatedWatts ?? 0, 4.4948, accuracy: 1e-8)
        }
    }

    func testConflictingEvidenceIsNotAnInputMeasurement() {
        let coil = PowerSensor(key: "VQ1u", name: "", kind: .voltage, value: 6.8)
        let conflict = PowerReading(details: ["IsWireless": false], sensors: [coil])
        XCTAssertNil(conflict.connection)
        XCTAssertNil(conflict.watts)
        let excessive = PowerReading(sensors: [
            .init(key: "VQ0u", name: "", kind: .voltage, value: 48),
            .init(key: "IQ0u", name: "", kind: .current, value: 10)
        ])
        XCTAssertNil(excessive.watts)
        let duplicate = PowerReading(sensors: cable + [
            .init(key: "", name: "rail IQ0u", kind: .current, value: 0)
        ])
        XCTAssertEqual(duplicate.amps, 2.6)
    }
}
