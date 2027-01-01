import Foundation
import XCTest
@testable import ToolboxCore

final class HistorySaveOrderTests: XCTestCase {
    func testOldAsyncResultCannotReplaceLatestCheckpoint() {
        for latestFailed in [false, true] {
            var warning = !latestFailed
            var order = HistorySaveOrder()
            let ordinary = order.submit()
            let pause = order.submit()
            if order.accept(pause) { warning = latestFailed }
            if order.accept(ordinary) { warning = !latestFailed }
            XCTAssertEqual(warning, latestFailed)
            XCTAssertFalse(order.accept(pause))
        }
    }

    func testFirstResultCannotClearANewerPendingWarning() {
        var order = HistorySaveOrder()
        let requests = (0..<100).map { _ in order.submit() }
        for token in requests.dropLast() { XCTAssertFalse(order.accept(token)) }
        XCTAssertTrue(order.accept(requests[99]))
        let retry = order.submit()
        XCTAssertTrue(order.accept(retry))
    }
}
