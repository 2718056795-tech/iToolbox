import XCTest
@testable import ToolboxCore

final class DashboardTests: XCTestCase {
    func testLayoutStorage() {
        var value = Layout()
        value.order.reverse()
        value.hidden.insert(.network)
        XCTAssertEqual(Layout(stored: value.stored).visible, [.heat, .adapter, .power])
        value.order.append(.network)
        XCTAssertEqual(Layout(stored: value.stored), Layout())
        XCTAssertEqual(Layout(stored: "bad"), Layout())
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
