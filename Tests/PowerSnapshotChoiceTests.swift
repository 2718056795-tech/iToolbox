import XCTest
@testable import ToolboxCore

final class PowerSnapshotChoiceTests: XCTestCase {
    private let menu = [
        ["Index": 1, "MaxVoltage": 5000, "MaxCurrent": 3000],
        ["Index": 2, "MaxVoltage": 9000, "MaxCurrent": 3000]
    ]

    func testEitherExplicitDisconnectBeatsAnAffirmativeFlag() {
        let states: [Bool?] = [nil, false, true]
        for registry in states {
            for battery in states {
                let expected: Bool? = if registry == false || battery == false { false } else { registry ?? battery }
                XCTAssertEqual(PowerSnapshotChoice.connection(registry: registry, battery: battery), expected)
            }
        }
    }

    func testStaleRegistryFlagCannotPublishTheOldAdapterAfterUnplugging() {
        let connected = PowerSnapshotChoice.connection(registry: true, battery: false)
        let reading = PowerReading(externalConnected: connected, details: [
            "Name": "Desk Charger", "IsWireless": false, "Voltage": 9000, "Current": 3000, "Watts": 27,
            "UsbHvcMenu": menu
        ])
        let card = AdapterSummary(reading, deviceIdentifier: "iPhone16,2")
        XCTAssertFalse(card.connected)
        XCTAssertEqual(card.detail, "未连接充电器")
        XCTAssertNil(reading.deviceName)
        XCTAssertNil(reading.contract)
        XCTAssertNil(card.metric)
    }

    func testUnavailableAndInvalidSourcesDoNotHideAUsableRegistrySnapshot() {
        let powerd = PowerSnapshotChoice(["Watts": 65535, "Name": "Unknown"], source: "powerd")
        let emptyAdapter = PowerSnapshotChoice([:], source: "AdapterDetails")
        let raw = PowerSnapshotChoice(["AdapterVoltage": 9000, "Current": 3000, "IsWireless": 0],
                                      source: "AppleRawAdapterDetails")
        XCTAssertNil(PowerSnapshotChoice.preferred([powerd, emptyAdapter, nil]))
        XCTAssertEqual(PowerSnapshotChoice.preferred([powerd, emptyAdapter, raw])?.source,
                       "AppleRawAdapterDetails")
    }

    func testSameSerialAllowsACompleteRawSnapshotWithoutMergingDictionaries() throws {
        let powerd = PowerSnapshotChoice([
            "SerialString": "CHARGER-A", "Watts": 27, "Source": "Primary"
        ], source: "powerd")
        let raw = PowerSnapshotChoice([
            "SerialString": "CHARGER-A", "Watts": 27, "Name": "Desk Charger", "Manufacturer": "Lab",
            "Model": 13, "AdapterVoltage": 9000, "Current": 3000, "IsWireless": 0, "UsbHvcMenu": menu
        ], source: "AppleRawAdapterDetails")
        let snapshot = try XCTUnwrap(PowerSnapshotChoice.preferred([powerd, raw]))
        XCTAssertEqual(snapshot.source, "AppleRawAdapterDetails")
        XCTAssertNil(snapshot.details["Source"])
        let reading = PowerReading(externalConnected: true, details: snapshot.details)
        XCTAssertEqual(reading.deviceName, "Desk Charger")
        XCTAssertEqual(reading.negotiatedWatts, 27)
        XCTAssertEqual(reading.transport(deviceIdentifier: "iPhone16,2"), "USB-C")
    }

    func testSameManufacturerAndModelCanFillACurrentlyMissingHandshake() {
        let powerd = PowerSnapshotChoice(["Manufacturer": "Lab", "Model": 13], source: "powerd")
        let adapter = PowerSnapshotChoice([
            "Manufacturer": "Lab", "Model": "13", "Name": "Desk Charger", "Voltage": 9000, "Current": 3000,
            "IsWireless": false, "UsbHvcMenu": menu
        ], source: "AdapterDetails")
        XCTAssertEqual(PowerSnapshotChoice.preferred([powerd, adapter])?.source, "AdapterDetails")
    }

    func testEqualWattsAndCommonContractCannotEstablishAdapterIdentity() {
        let wattsOnly = PowerSnapshotChoice(["Watts": 27], source: "powerd")
        let anonymous = PowerSnapshotChoice([
            "Watts": 27, "Voltage": 9000, "Current": 3000, "IsWireless": 0
        ], source: "powerd")
        let named = PowerSnapshotChoice([
            "Watts": 27, "AdapterVoltage": 9000, "Current": 3000, "IsWireless": false,
            "Name": "Backup Charger", "UsbHvcMenu": menu
        ], source: "AdapterDetails")
        for powerd in [wattsOnly, anonymous] {
            let snapshot = PowerSnapshotChoice.preferred([powerd, named])
            XCTAssertEqual(snapshot?.source, "powerd")
            XCTAssertNil(snapshot?.details["Name"])
        }
    }

    func testMatchingAnonymousContractAndPathCanExposeAdditionalElectricalFields() {
        let powerd = PowerSnapshotChoice([
            "Voltage": 9000, "Current": 3000, "IsWireless": false, "Watts": 27
        ], source: "powerd")
        let adapter = PowerSnapshotChoice([
            "AdapterVoltage": 9000, "Current": 3000, "IsWireless": 0,
            "Watts": 27, "UsbHvcMenu": menu, "UsbHvcHvcIndex": 2, "AdapterPowerTier": 2
        ], source: "AdapterDetails")
        XCTAssertEqual(PowerSnapshotChoice.preferred([powerd, adapter])?.source, "AdapterDetails")
    }

    func testConflictsAndLossOfPrimaryDataKeepTheWholePrimarySnapshot() {
        let powerd = PowerSnapshotChoice([
            "SerialString": "CHARGER-A", "Voltage": 9000, "Current": 3000, "IsWireless": 0, "Watts": 27
        ], source: "powerd")
        let base: [String: Any] = [
            "SerialString": "CHARGER-A", "Voltage": 9000, "Current": 3000, "IsWireless": false, "Watts": 27,
            "Name": "Backup Charger", "UsbHvcMenu": menu
        ]
        let variants: [[String: Any?]] = [["SerialString": "CHARGER-B"], ["Voltage": 5000],
                                         ["IsWireless": true], ["Watts": nil]]
        for variant in variants {
            var details = base
            for (field, value) in variant { details[field] = value }
            let backup = PowerSnapshotChoice(details, source: "AdapterDetails")
            let snapshot = PowerSnapshotChoice.preferred([powerd, backup])
            XCTAssertEqual(snapshot?.source, "powerd")
            XCTAssertNil(snapshot?.details["Name"])
        }
    }

    func testEquivalentSnapshotsKeepSourcePriority() {
        let details: [String: Any] = ["Name": "Desk Charger", "AdapterVoltage": 9000, "Current": 3000]
        let powerd = PowerSnapshotChoice(details, source: "powerd")
        let adapter = PowerSnapshotChoice(details, source: "AdapterDetails")
        XCTAssertEqual(PowerSnapshotChoice.preferred([powerd, adapter])?.source, "powerd")
    }
}
