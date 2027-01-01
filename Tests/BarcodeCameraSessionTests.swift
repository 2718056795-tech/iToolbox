import XCTest
@testable import ToolboxCore

final class BarcodeCameraSessionTests: XCTestCase {
    func testPermissionAlertCanDeactivateTheSceneWithoutStartingTwoRequests() {
        var session = BarcodeCameraSession()
        XCTAssertTrue(session.activate(.needsPermission))
        session.suspend()
        XCTAssertFalse(session.activate(.needsPermission, retry: true))
        XCTAssertFalse(session.activate(.needsPermission))
        XCTAssertEqual(session.phase, .requesting)
        session.permissionReturned(.ready)
        XCTAssertEqual(session.phase, .scanning(1))
        XCTAssertFalse(session.activate(.ready))
        XCTAssertEqual(session.phase, .scanning(1))
    }

    func testPermissionReplyWhileInactiveOrDismissedDoesNotTouchCamera() {
        var probes = 0
        func check() -> BarcodeCameraSession.Access { probes += 1; return .ready }
        for cancel in [false, true] {
            var session = BarcodeCameraSession()
            XCTAssertTrue(session.activate(.needsPermission))
            if cancel { session.cancel() } else { session.suspend() }
            session.permissionReturned(check())
            XCTAssertEqual(session.phase, cancel ? .finished : .inactive)
            XCTAssertFalse(session.activate(.ready))
            XCTAssertEqual(session.phase, cancel ? .finished : .scanning(1))
        }
        XCTAssertEqual(probes, 0)
    }

    func testBlockedStatesDoNotPromptAndSettingsReturnRechecksAccess() {
        var session = BarcodeCameraSession()
        let reasons: [BarcodeCameraSession.Problem] = [.missingPurpose, .unsupported, .restricted, .denied, .noDecision, .unavailable]
        for reason in reasons {
            XCTAssertFalse(session.activate(.blocked(reason)))
            XCTAssertEqual(session.phase, .blocked(reason))
            XCTAssertFalse(session.finish(1))
        }
        XCTAssertTrue(session.activate(.needsPermission))
        session.permissionReturned(.blocked(.denied))
        XCTAssertEqual(session.phase, .blocked(.denied))
        session.suspend()
        XCTAssertFalse(session.activate(.ready))
        XCTAssertEqual(session.phase, .scanning(1))
    }

    func testUndeterminedReplyStopsUntilRetry() {
        for inactive in [false, true] {
            var session = BarcodeCameraSession()
            XCTAssertTrue(session.activate(.needsPermission))
            if inactive { session.suspend() }
            session.permissionReturned(.needsPermission)
            XCTAssertFalse(session.activate(.needsPermission))
            XCTAssertEqual(session.phase, .blocked(.noDecision))
            XCTAssertTrue(session.activate(.needsPermission, retry: true))
            session.permissionReturned(.ready)
            XCTAssertEqual(session.phase, .scanning(1))
        }
    }

    func testRetryAndResumeRejectOldCallbacksAndOnlyDeliverOnce() {
        var session = BarcodeCameraSession()
        XCTAssertFalse(session.activate(.ready))
        XCTAssertTrue(session.finish(1, failure: .unavailable))
        XCTAssertFalse(session.finish(1))
        XCTAssertFalse(session.activate(.ready))
        XCTAssertEqual(session.phase, .scanning(2))
        XCTAssertFalse(session.finish(1, failure: .denied))
        session.suspend()
        XCTAssertFalse(session.finish(2))
        XCTAssertFalse(session.activate(.ready))
        XCTAssertFalse(session.finish(2, failure: .unavailable))
        // didAdd, didUpdate and didTap can refer to the same code.
        let accepted = (0..<3).map { _ in session.finish(3) }
        XCTAssertEqual(accepted, [true, false, false])
        session.suspend()
        XCTAssertFalse(session.activate(.ready))
        XCTAssertFalse(session.activate(.needsPermission))
        XCTAssertEqual(session.phase, .finished)
    }

    func testMissingDecisionHasFallbackWithoutDuplicatingPrompt() {
        var session = BarcodeCameraSession()
        XCTAssertTrue(session.activate(.needsPermission))
        session.permissionWaitElapsed(.needsPermission)
        XCTAssertEqual(session.phase, .blocked(.noDecision))
        XCTAssertFalse(session.activate(.needsPermission, retry: true))
        session.permissionWaitElapsed(.needsPermission)
        XCTAssertEqual(session.phase, .blocked(.noDecision))
        session.permissionReturned(.ready)
        XCTAssertEqual(session.phase, .scanning(1))
        session.permissionWaitElapsed(.blocked(.unavailable))
        XCTAssertEqual(session.phase, .scanning(1))
    }

    func testLatePermissionDoesNotReopenCancelledCover() {
        var session = BarcodeCameraSession()
        XCTAssertTrue(session.activate(.needsPermission))
        session.permissionWaitElapsed(.needsPermission)
        session.cancel()
        session.permissionReturned(.ready)
        XCTAssertEqual(session.phase, .finished)
        var changed = BarcodeCameraSession()
        XCTAssertTrue(changed.activate(.needsPermission))
        changed.permissionWaitElapsed(.blocked(.denied))
        XCTAssertEqual(changed.phase, .blocked(.denied))
        changed.permissionReturned(.ready)
        XCTAssertEqual(changed.phase, .blocked(.denied))
    }

    func testCancelBeatsLateSuccessAndFailure() {
        var session = BarcodeCameraSession()
        XCTAssertFalse(session.activate(.ready))
        session.cancel()
        XCTAssertFalse(session.finish(1))
        XCTAssertFalse(session.finish(1, failure: .unavailable))
        XCTAssertFalse(session.activate(.ready))
        XCTAssertEqual(session.phase, .finished)
    }
}
