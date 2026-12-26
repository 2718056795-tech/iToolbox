import XCTest
@testable import ToolboxCore

final class AdapterSummaryTests: XCTestCase {
    private let device = "iPhone16,2"

    func testUnknownBrandStillShowsConnectionAndContractInsteadOfInputOrRating() throws {
        let data = PowerReading(externalConnected: true, details: [
            "Watts": 35, "Voltage": 9000, "Current": 3000, "Source": "RawCode",
            "UsbHvcMenu": [["Index": 1, "MaxVoltage": 20000, "MaxCurrent": 3000]]
        ], sensors: [
            .init(key: "VQ0u", name: "", kind: .voltage, value: 8.85),
            .init(key: "IQ0u", name: "", kind: .current, value: 0.92)
        ])
        let card = AdapterSummary(data, deviceIdentifier: device)
        XCTAssertEqual(try XCTUnwrap(data.watts), 8.142, accuracy: 0.0001)
        XCTAssertEqual(card.title, "充电头识别")
        XCTAssertEqual(card.detail, "USB-C · 9 V × 3 A")
        XCTAssertEqual(card.metric, .init(label: "协商上限", value: "27 W"))
        XCTAssertFalse(card.spoken.contains("未识别"))
        XCTAssertFalse(card.spoken.contains("RawCode"))
        XCTAssertFalse(card.spoken.contains("35 W"))
        XCTAssertFalse(card.spoken.contains("60 W"))
    }

    func testOneReportedFieldIsUsefulButDoesNotBecomeAHistoryKey() {
        for (key, field) in [("Name", "Desk Charger"), ("Description", "Travel Adapter"),
                             ("Manufacturer", "Lab"), ("Model", "0x1010")] {
            let reading = PowerReading(externalConnected: true, details: [key: field, "IsWireless": false])
            let card = AdapterSummary(reading, deviceIdentifier: device)
            XCTAssertEqual(card.title, field)
            XCTAssertEqual(card.detail, "USB-C")
            XCTAssertNil(card.metric)
            XCTAssertNil(reading.identity)
            XCTAssertNil(reading.adapterKey)
        }
    }

    func testLongNameHasShortAlternativeAndSerialStaysOutOfVoiceOver() {
        let data = PowerReading(externalConnected: true, details: [
            "Name": "USB-C Power Adapter with a long product name", "Manufacturer": "Lab",
            "Model": "X2", "SerialString": "Private", "Voltage": 9050, "Current": 2125, "IsWireless": false
        ])
        let card = AdapterSummary(data, deviceIdentifier: device)
        XCTAssertEqual(card.title, data.deviceName)
        XCTAssertEqual(card.shortTitle, "Lab · X2")
        XCTAssertEqual(card.detail, "USB-C · 9.05 V × 2.125 A")
        XCTAssertTrue(card.spoken.contains("连接方式 USB-C"))
        XCTAssertTrue(card.spoken.contains("协商档位 9.05 V × 2.125 A"))
        XCTAssertFalse(card.spoken.contains("Private"))
    }

    func testRawSourceOrNameDoesNotEstablishPhysicalConnection() {
        let data = PowerReading(externalConnected: true, details: [
            "Name": "USB-C", "Source": "USB-C", "IsWireless": true, "Voltage": 6800, "Current": 661
        ])
        let card = AdapterSummary(data, deviceIdentifier: device)
        XCTAssertTrue(card.wireless)
        XCTAssertEqual(card.title, "充电头识别")
        XCTAssertEqual(card.detail, "无线 · 6.8 V × 0.661 A")
        XCTAssertEqual(card.metric, .init(label: "协商上限", value: "4.5 W"))
        XCTAssertEqual(AdapterSummary(PowerReading(externalConnected: true, details: ["Source": "USB-C"]),
                                      deviceIdentifier: device).detail, "已接入电源")
    }

    func testProfileWithoutNegotiationShowsCountAndDoesNotInventPower() {
        let profile = ["Index": 3, "MaxVoltage": 15000, "MaxCurrent": 2000]
        let data = PowerReading(externalConnected: true, details: [
            "UsbHvcMenu": [profile], "UsbHvcHvcIndex": 3, "AdapterPowerTier": 2
        ])
        let card = AdapterSummary(data, deviceIdentifier: device)
        XCTAssertEqual(card.detail, "USB-C · 1 个档位")
        XCTAssertNil(card.metric)
        XCTAssertFalse(card.spoken.contains("协商"))
    }

    func testSeparateReportedWattsAndTierFallback() {
        let reading = PowerReading(externalConnected: true, details: [
            "IsWireless": false, "AdapterPowerTier": 2, "Watts": 32.5, "Voltage": 9000
        ])
        let card = AdapterSummary(reading, deviceIdentifier: "iPhone14,5")
        XCTAssertEqual(card.detail, "Lightning · 功率等级 2")
        XCTAssertEqual(card.metric, .init(label: "上报功率", value: "32.5 W"))
        XCTAssertFalse(card.spoken.contains("协商"))
    }

    func testUnplugAndUnknownStateDoNotKeepPreviousAdapterOnScreen() {
        let fields: [String: Any] = ["Manufacturer": "Lab", "Model": "X2", "Voltage": 9000, "Current": 3000]
        for state in [false, nil] as [Bool?] {
            let data = PowerReading(externalConnected: state, details: fields)
            let card = AdapterSummary(data, deviceIdentifier: device)
            XCTAssertEqual(card.detail, state == false ? "未连接充电器" : "供电状态未知")
            XCTAssertFalse(card.spoken.contains("Lab"))
            XCTAssertNil(card.metric)
            XCTAssertFalse(card.connected)
        }
    }

    func testDuplicateSerialLabelAndConnectorAreNotProductNames() {
        let fields: [String: Any] = ["Name": "USB-C", "Model": "Private", "SerialString": "Private",
                                     "IsWireless": false, "Manufacturer": "Lab"]
        let card = AdapterSummary(PowerReading(externalConnected: true, details: fields), deviceIdentifier: device)
        XCTAssertEqual(card.title, "Lab")
        XCTAssertFalse(card.spoken.contains("Private"))
        XCTAssertEqual(card.spoken.components(separatedBy: "USB-C").count, 2)
    }

    func testDescriptionRescuesGenericOrPrivateNameInBothViews() {
        for name in ["USB-C", "USB‑C", "USB C", "  lightning ", "usb", "无线", "有线", "ITB12345"] {
            let data = PowerReading(externalConnected: true, details: [
                "Name": name, "Description": "Desk Charger", "SerialString": "ITB12345",
                "IsWireless": false, "Voltage": 9000, "Current": 3000
            ])
            XCTAssertEqual(data.deviceName, "Desk Charger")
            let summary = AdapterSummary(data, deviceIdentifier: device)
            XCTAssertEqual(summary.title, data.deviceName)
            XCTAssertEqual(summary.detail, "USB-C · 9 V × 3 A")
            XCTAssertNil(data.identity)
        }
    }

    func testRepeatedSerialIsNeverSavedAsAnIdentityOrShownInPreview() throws {
        let serial = "ITB12345"
        for field in ["Manufacturer", "Model", "Name", "Description"] {
            var fields: [String: Any] = [
                "Manufacturer": "Lab", "Model": "M2", "SerialString": serial,
                "Voltage": 9000, "Current": 3000, "IsWireless": false
            ]
            fields[field] = "USB Charger · " + serial.lowercased()
            let data = PowerReading(externalConnected: true, details: fields)
            let summary = AdapterSummary(data, deviceIdentifier: device)
            XCTAssertEqual(data.serial, serial)
            XCTAssertFalse(summary.spoken.lowercased().contains(serial.lowercased()))
            if field == "Manufacturer" || field == "Model" {
                XCTAssertNil(data.identity)
                XCTAssertNil(data.adapterKey)
            } else {
                XCTAssertEqual(data.identity, "Lab · M2")
            }
            var book = HistoryBook()
            book.record(at: Date(), connected: true, watts: 8.2, temperature: nil,
                        identity: data.identity, adapterKey: data.adapterKey)
            let entry = try XCTUnwrap(book.current)
            let json = try JSONEncoder().encode(entry)
            XCTAssertFalse(String(decoding: json, as: UTF8.self).lowercased().contains(serial.lowercased()))
        }
    }

    func testNumericModelMatchingSerialIsHiddenButShortSerialDoesNotEraseNames() {
        let reading = PowerReading(externalConnected: true, details: [
            "Manufacturer": "Lab", "Name": "35W USB-C Power Adapter",
            "SerialString": "35", "Model": 35
        ])
        XCTAssertNil(reading.model)
        XCTAssertNil(reading.identity)
        XCTAssertNil(reading.adapterKey)
        XCTAssertEqual(reading.deviceName, "35W USB-C Power Adapter")
        XCTAssertEqual(reading.serial, "35")
        let marked = PowerReading(externalConnected: true, details: [
            "Manufacturer": "Lab", "Name": "Dock S/N:35", "Description": "Desk Dock",
            "SerialString": "35", "Model": "ITB-35"
        ])
        XCTAssertEqual(marked.deviceName, "Desk Dock")
        XCTAssertNil(marked.identity)
    }
}
