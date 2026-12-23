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
        XCTAssertEqual(result.reportedWatts, 88)
    }

    func testRawFieldsHaveNoFallbackAndSerialIsNotAnIdentifier() {
        var details: [String: Any] = ["Source": 2, "AdapterPowerTier": 3, "SerialString": "test-only",
                                      "Voltage": 9000, "Current": 3000, "UsbHvcMenu": menu]
        let a = PowerReading(details: details, source: "test fixture")
        XCTAssertEqual(a.adapterSource, "2")
        XCTAssertEqual(a.source, "test fixture")
        XCTAssertEqual(a.powerTier, 3)
        XCTAssertEqual(a.serial, "test-only")
        XCTAssertNil(a.reportedWatts)
        XCTAssertNil(a.identity)
        XCTAssertEqual(a.negotiatedWatts, 27)
        XCTAssertEqual(a.advertisedWatts, 30)
        details["Source"] = "USB"
        details["Watts"] = 32.5
        details["SerialString"] = "different-test-only"
        let b = PowerReading(details: details)
        XCTAssertEqual(b.adapterSource, "USB")
        XCTAssertEqual(b.reportedWatts, 32.5)
        XCTAssertEqual(b.adapterKey, a.adapterKey)
        XCTAssertNil(b.watts)
        let unplugged = PowerReading(externalConnected: false, details: details, sensors: cable)
        XCTAssertNil(unplugged.serial)
        XCTAssertNil(unplugged.adapterSource)
        XCTAssertNil(unplugged.powerTier)
        XCTAssertNil(unplugged.reportedWatts)
        XCTAssertNil(unplugged.usbVolts)
        XCTAssertNil(unplugged.usbAmps)
    }

    func testHandshakeSourcePrefersSystemValueToInferredPort() {
        let text = PowerReading(externalConnected: true, details: ["Source": "USB"], sensors: cable)
        let number = PowerReading(externalConnected: true, details: ["Source": 2], sensors: cable)
        XCTAssertEqual(text.handshakeSource(deviceIdentifier: "iPhone16,1"), "USB")
        XCTAssertEqual(number.handshakeSource(deviceIdentifier: "iPhone16,1"), "2")
    }

    func testHandshakeSourceFallsBackToConnectedInput() {
        let wired = PowerReading(externalConnected: true, sensors: cable)
        let lightning = PowerReading(externalConnected: true, details: ["IsWireless": false])
        let wireless = PowerReading(externalConnected: true, details: ["IsWireless": true])
        let profiles = PowerReading(externalConnected: true, details: ["UsbHvcMenu": menu])
        XCTAssertEqual(wired.handshakeSource(deviceIdentifier: "iPhone15,4"), "USB-C")
        XCTAssertEqual(wired.handshakeSource(deviceIdentifier: "iPhone16,2"), "USB-C")
        XCTAssertNil(PowerReading(externalConnected: true).handshakeSource(deviceIdentifier: "iPhone16,2"))
        XCTAssertEqual(lightning.handshakeSource(deviceIdentifier: "iPhone15,3"), "Lightning")
        XCTAssertEqual(wireless.handshakeSource(deviceIdentifier: "iPhone16,1"), "无线")
        XCTAssertEqual(profiles.handshakeSource(deviceIdentifier: "iPhone16,1"), "USB-C")
    }

    func testHandshakeSourceRejectsDisconnectedOrConflictingInputs() {
        let unplugged = PowerReading(externalConnected: false,
                                     details: ["Source": "USB", "UsbHvcMenu": menu], sensors: cable)
        let conflict = PowerReading(externalConnected: true,
                                    details: ["IsWireless": true, "UsbHvcMenu": menu], sensors: cable)
        XCTAssertNil(unplugged.handshakeSource(deviceIdentifier: "iPhone16,1"))
        XCTAssertNil(conflict.handshakeSource(deviceIdentifier: "iPhone16,1"))
    }

    func testConnectionFlagsRejectNonBooleanRegistryValues() {
        XCTAssertEqual(PowerReading.connectionFlag(true), true)
        XCTAssertEqual(PowerReading.connectionFlag(1), true)
        XCTAssertEqual(PowerReading.connectionFlag(false), false)
        XCTAssertEqual(PowerReading.connectionFlag(0), false)
        for invalid in [-1, 2, 65535, 0.1, Double.nan, Double.infinity, "1", NSNull()] as [Any] {
            XCTAssertNil(PowerReading.connectionFlag(invalid))
        }
        XCTAssertNil(PowerReading.connectionFlag(nil))
    }

    func testNumericModelPlaceholdersDoNotCreateChargerIdentity() {
        for invalid in [0, -1, 65535, 4294967295] {
            let reading = PowerReading(details: ["Manufacturer": "Fixture", "Model": invalid])
            XCTAssertNil(reading.model)
            XCTAssertNil(reading.identity)
            XCTAssertNil(reading.adapterKey)
        }
    }

    func testAdapterMetadataRejectsInvalidNumbersAndFlags() {
        for bad in [true, 65535, -1, Double.nan, Double.infinity] as [Any] {
            let result = PowerReading(details: ["Watts": bad, "Source": bad, "AdapterPowerTier": bad])
            XCTAssertNil(result.reportedWatts)
            XCTAssertNil(result.adapterSource)
            XCTAssertNil(result.powerTier)
        }
        XCTAssertNil(PowerReading(details: ["IsWireless": 2]).connection)
        XCTAssertNil(PowerReading(details: ["IsWireless": 1], sensors: cable).watts)
        XCTAssertNil(PowerReading(details: ["IsWireless": 1], sensors: cable).connection)
        XCTAssertEqual(PowerReading(details: ["IsWireless": 0], sensors: cable).connection, "有线")
    }

    func testBothInputRailsRemainDistinct() {
        let sensors = cable + [
            PowerSensor(key: "VQ1u", name: "", kind: .voltage, value: 6.5),
            PowerSensor(key: "IQ1u", name: "", kind: .current, value: 0.5)
        ]
        let mixed = PowerReading(sensors: sensors)
        XCTAssertNil(mixed.connection)
        XCTAssertNil(mixed.watts)
        XCTAssertEqual(mixed.usbVolts, 9)
        XCTAssertEqual(mixed.usbAmps, 2.6)
        XCTAssertEqual(mixed.wirelessVolts, 6.5)
        XCTAssertEqual(mixed.wirelessAmps, 0.5)
        let coil = PowerReading(details: ["IsWireless": true], sensors: sensors)
        XCTAssertEqual(coil.watts, 3.25)
        XCTAssertNil(coil.adapterSource)
        let unplugged = PowerReading(externalConnected: false, details: ["IsWireless": true], sensors: sensors)
        XCTAssertNil(unplugged.wirelessVolts)
        XCTAssertNil(unplugged.wirelessAmps)
        XCTAssertNil(unplugged.watts)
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
        XCTAssertEqual(result.batteryCelsius, 34)
        XCTAssertEqual(PowerReading(externalConnected: false, sensors: sensors).batteryCelsius, 34)
        XCTAssertNil(PowerReading(sensors: [
            .init(key: "", name: "Battery charger", kind: .temperature, value: 42),
            .init(key: "", name: "Wireless battery coil", kind: .temperature, value: 40),
            .init(key: "", name: "PMU tdie1", kind: .temperature, value: 38),
            .init(key: "", name: "Battery tcal", kind: .temperature, value: 32)
        ]).batteryCelsius)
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
