import XCTest
@testable import ToolboxCore

final class TagExchangeTests: XCTestCase {
    func testOnlyAWriteSubmittedToTheDeviceNeedsReadbackOnInterruption() {
        var exchange = TagExchange.idle
        XCTAssertFalse(exchange.claimTag())
        XCTAssertFalse(exchange.submitWrite())
        XCTAssertFalse(exchange.uncertainIfInterrupted)
        exchange = .waiting
        XCTAssertFalse(exchange.uncertainIfInterrupted)
        XCTAssertFalse(exchange.submitWrite())
        XCTAssertTrue(exchange.claimTag())
        XCTAssertFalse(exchange.uncertainIfInterrupted) // Reading or checking capacity.
        XCTAssertTrue(exchange.submitWrite())
        XCTAssertTrue(exchange.uncertainIfInterrupted)
        exchange = .idle
        XCTAssertFalse(exchange.uncertainIfInterrupted)
    }

    func testRepeatedDiscoveryAndCallbackCannotWriteTwice() {
        var exchange = TagExchange.waiting
        XCTAssertTrue(exchange.claimTag())
        XCTAssertFalse(exchange.claimTag())
        XCTAssertTrue(exchange.submitWrite())
        XCTAssertFalse(exchange.claimTag())
        XCTAssertFalse(exchange.submitWrite())
        XCTAssertTrue(exchange.uncertainIfInterrupted)
    }
}
