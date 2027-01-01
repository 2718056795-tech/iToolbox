#if targetEnvironment(simulator)
import XCTest
@testable import iToolbox

final class DriveClearModelTests: XCTestCase {
    @MainActor
    func testSameNameArrivalBlocksBothClearAndLeaveUntilFreshConfirmation() throws {
        for action in [DriveClearRequest.Action.reset, .leave] {
            let drive = DriveModel()
            let a = try DriveFile(name: "Same.txt", size: 0)
            let b = try DriveFile(name: "Same.txt", size: 0)
            let outgoing = try DriveFile(name: "Selected.txt", size: 0)
            drive.sending = [outgoing]
            drive.received = [a]
            XCTAssertNil(drive.requestClear(action))
            let original = try XCTUnwrap(drive.pendingClear)
            XCTAssertEqual(original.unsavedCount, 1)

            drive.received.insert(b, at: 0)
            XCTAssertNil(drive.confirmClear(original))
            XCTAssertNil(drive.pendingClear)
            XCTAssertNotNil(drive.clearNotice)
            XCTAssertEqual(drive.received.map(\.id), [b.id, a.id])
            XCTAssertEqual(drive.sending.map(\.id), [outgoing.id])
            XCTAssertTrue(drive.saved.isEmpty)

            XCTAssertNil(drive.requestClear(action))
            let cancelled = try XCTUnwrap(drive.pendingClear)
            XCTAssertEqual(cancelled.unsavedCount, 2)
            XCTAssertNil(drive.clearNotice)
            drive.cancelClear()
            XCTAssertNil(drive.confirmClear(cancelled))
            XCTAssertEqual(drive.received.map(\.id), [b.id, a.id])

            XCTAssertNil(drive.requestClear(action))
            let current = try XCTUnwrap(drive.pendingClear)
            XCTAssertNil(drive.confirmClear(cancelled))
            XCTAssertEqual(drive.pendingClear?.id, current.id)
            XCTAssertEqual(drive.confirmClear(current), action)
            XCTAssertTrue(drive.sending.isEmpty && drive.received.isEmpty)
            XCTAssertNil(drive.confirmClear(current))
        }
    }

    @MainActor
    func testLateSaveAndNewReceiptKeepBothItemsAndExistingMessages() throws {
        let drive = DriveModel()
        let a = try DriveFile(name: "A.txt", size: 0)
        let b = try DriveFile(name: "B.txt", size: 0)
        drive.received = [a]
        XCTAssertNil(drive.requestClear(.leave))
        let request = try XCTUnwrap(drive.pendingClear)
        drive.saved.insert(a.id)
        drive.received.insert(b, at: 0)
        drive.message = "会话已停止。"
        drive.importIssue = "保留原提示"
        XCTAssertNil(drive.confirmClear(request))
        XCTAssertEqual(drive.received.map(\.id), [b.id, a.id])
        XCTAssertEqual(drive.saved, [a.id])
        XCTAssertEqual(drive.message, "会话已停止。")
        XCTAssertEqual(drive.importIssue, "保留原提示")
        XCTAssertTrue(drive.needsClearConfirmation)
    }

    @MainActor
    func testUnchangedInboxConfirmsOnceAndSavedOnlyClearsDirectly() throws {
        let drive = DriveModel()
        let a = try DriveFile(name: "First.txt", size: 0)
        drive.received = [a]
        XCTAssertNil(drive.requestClear(.leave))
        let request = try XCTUnwrap(drive.pendingClear)
        XCTAssertEqual(drive.confirmClear(request), .leave)
        XCTAssertTrue(drive.received.isEmpty)
        XCTAssertNil(drive.pendingClear)
        XCTAssertNil(drive.clearNotice)

        let saved = try DriveFile(name: "Saved.txt", size: 0)
        drive.received = [saved]
        drive.saved.insert(saved.id)
        XCTAssertFalse(drive.needsClearConfirmation)
        XCTAssertEqual(drive.requestClear(.reset), .reset)
        XCTAssertNil(drive.pendingClear)
        XCTAssertTrue(drive.received.isEmpty && drive.saved.isEmpty)
    }
}
#endif
