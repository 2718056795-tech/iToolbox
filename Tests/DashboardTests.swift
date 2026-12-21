import XCTest
@testable import ToolboxCore

final class DashboardTests: XCTestCase {
    func testLayoutStorage() {
        var value = Layout()
        value.order.reverse()
        value.hidden.insert(.adapter)
        XCTAssertEqual(Layout(stored: value.stored).visible, [.heat, .power])
        value.order.append(.heat)
        XCTAssertEqual(Layout(stored: value.stored), Layout())
        XCTAssertEqual(Layout(stored: "bad"), Layout())
    }

    func testRetiredCardRemovedFromLegacyOrderAndVisibility() {
        let old = #"{"order":["heat","network","power","adapter"],"hidden":["network","power"]}"#
        let migrated = Layout(stored: old)
        XCTAssertEqual(migrated.order, [.heat, .power, .adapter])
        XCTAssertEqual(migrated.hidden, [.power])
        XCTAssertEqual(migrated.visible, [.heat, .adapter])
        XCTAssertFalse(migrated.stored.contains("network"))
        XCTAssertEqual(Layout(stored: migrated.stored), migrated)
    }

    func testLegacyOnlyVisibleCardWasRetired() {
        let old = #"{"order":["network","adapter","heat","power"],"hidden":["power","heat","adapter"]}"#
        let migrated = Layout(stored: old)
        XCTAssertEqual(migrated.order, [.adapter, .heat, .power])
        XCTAssertTrue(migrated.visible.isEmpty)
    }

    func testDamagedLegacyLayoutFallsBackToDefaults() {
        for value in [
            #"{"order":["heat","network","power","adapter","network"],"hidden":[]}"#,
            #"{"order":["heat","network","power"],"hidden":[]}"#,
            #"{"order":["heat","unknown","power","adapter"],"hidden":[]}"#,
            #"{"order":["heat","power","adapter"],"hidden":["unknown"]}"#
        ] {
            XCTAssertEqual(Layout(stored: value), Layout())
        }
    }

    func testTraceGapsAndExpiry() {
        var trace = Trace()
        let date = Date()
        for (i, v) in [1.0, 2.0, nil, 3.0, .nan, 4.0].enumerated() {
            trace.append(v, at: date.addingTimeInterval(Double(i)))
        }
        trace.append(5, at: date.addingTimeInterval(10))
        XCTAssertEqual(trace.points.map(\.segment), [0, 0, 1, 2, 3])
        trace.append(nil, at: date.addingTimeInterval(311))
        XCTAssertTrue(trace.points.isEmpty)
    }
}
