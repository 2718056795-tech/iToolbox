import XCTest
@testable import ToolboxCore

final class DriveClearRequestTests: XCTestCase {
    func testCountOnlyIncludesUnsavedInboxItemsAndOrderDoesNotMatter() {
        let a = UUID(), b = UUID(), saved = UUID()
        let request = DriveClearRequest(.reset, received: [a, saved, b], saved: [saved, UUID()])
        XCTAssertEqual(request.unsavedCount, 2)
        XCTAssertTrue(request.covers(received: [b, a, saved], saved: [saved]))
        XCTAssertTrue(request.covers(received: [a, b], saved: [b]))
        XCTAssertTrue(request.covers(received: [], saved: []))
    }

    func testSameCountWithADifferentUnsavedIDStillNeedsConfirmation() {
        let a = UUID(), b = UUID()
        let request = DriveClearRequest(.leave, received: [a], saved: [])
        XCTAssertFalse(request.covers(received: [b, a], saved: []))
        XCTAssertFalse(request.covers(received: [b, a], saved: [a]))
        XCTAssertFalse(request.covers(received: [b], saved: []))
        XCTAssertTrue(request.covers(received: [b, a], saved: [b]))
        XCTAssertEqual(request.unsavedCount, 1)
    }

    func testActiveSessionWithNoUnsavedFilesCannotDiscardFirstArrival() {
        let a = UUID(), b = UUID()
        let request = DriveClearRequest(.reset, received: [a], saved: [a])
        XCTAssertEqual(request.unsavedCount, 0)
        XCTAssertTrue(request.covers(received: [a], saved: [a]))
        XCTAssertFalse(request.covers(received: [a], saved: []))
        XCTAssertFalse(request.covers(received: [b, a], saved: [a]))
    }

    func testRepeatedArrivalsInvalidateEachPreviousConfirmation() {
        var received: [UUID] = []
        for count in 0..<32 {
            let request = DriveClearRequest(.leave, received: received, saved: [])
            XCTAssertEqual(request.unsavedCount, count)
            XCTAssertTrue(request.covers(received: received, saved: []))
            received.insert(UUID(), at: 0)
            XCTAssertFalse(request.covers(received: received, saved: []))
        }
    }
}
