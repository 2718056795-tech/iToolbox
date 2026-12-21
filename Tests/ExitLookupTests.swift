import Foundation
import XCTest
@testable import ToolboxCore

/// All responses are fixtures. No request reaches a public address service.
final class ExitLookupTests: XCTestCase {
    func testPreferredProviderCompletesWithoutCallingAlternates() async throws {
        let outcome = await ExitLookup.lookup(.v4) { source, family in
            XCTAssertEqual(source, .ipinfo)
            XCTAssertEqual(family, .v4)
            return (200, Data(#"{"ip":"192.0.2.12","country":"ZZ","region":"Test Region","org":"Test Network"}"#.utf8))
        }
        let result = try XCTUnwrap(outcome.result)
        XCTAssertEqual(result.family, .v4)
        XCTAssertEqual(result.ip, "192.0.2.12")
        XCTAssertTrue(result.place.contains("Test Region"))
        XCTAssertEqual(result.carrier, "Test Network")
        XCTAssertEqual(outcome.attempts.map(\.source), [.ipinfo])
        XCTAssertNil(outcome.attempts.first?.error)
    }

    func testMismatchedOptionalJSONTypesDoNotDiscardValidAddress() async throws {
        let outcome = await ExitLookup.lookup(.v6) { source, family in
            XCTAssertEqual(source, .ipinfo)
            XCTAssertEqual(family, .v6)
            return (200, Data(#"{"ip":"2001:db8::1","country":null,"region":["bad"],"city":"Test City","org":42}"#.utf8))
        }
        let result = try XCTUnwrap(outcome.result)
        XCTAssertEqual(result.ip, "2001:db8::1")
        XCTAssertTrue(result.place.contains("Test City"))
        XCTAssertFalse(result.place.contains("bad"))
        XCTAssertEqual(result.carrier, "—")
        XCTAssertEqual(outcome.attempts.map(\.source), [.ipinfo])
    }

    func testTimeoutAndRateLimitingAdvanceToThirdSource() async throws {
        let outcome = await ExitLookup.lookup(.v4) { source, family in
            XCTAssertEqual(family, .v4)
            switch source {
            case .ipinfo: throw URLError(.timedOut)
            case .ipw: return (429, Data("192.0.2.21".utf8))
            case .ipify: return (200, Data(#"{"ip":"198.51.100.11"}"#.utf8))
            }
        }
        XCTAssertEqual(outcome.result?.ip, "198.51.100.11")
        XCTAssertEqual(outcome.attempts.map(\.source), [.ipinfo, .ipw, .ipify])
        XCTAssertEqual(outcome.attempts.map(\.error), [.expired, .rateLimited, nil])
        XCTAssertEqual(outcome.result?.provider, ExitSource.ipify.rawValue)
        XCTAssertNil(outcome.attempts.last?.error)
    }

    func testWrongFamilyFallsBackToPlainTextIPv6WithoutLeakingMetadata() async throws {
        let outcome = await ExitLookup.lookup(.v6) { source, family in
            XCTAssertEqual(family, .v6)
            switch source {
            case .ipinfo: return (200, Data(#"{"ip":"192.0.2.15","region":"Wrong Region","org":"Wrong ISP"}"#.utf8))
            case .ipw: return (200, Data(" 2001:db8::7\r\n".utf8))
            case .ipify: XCTFail("Stop when IPW returns a valid address"); throw URLError(.badURL)
            }
        }
        let result = try XCTUnwrap(outcome.result)
        XCTAssertEqual(result.ip, "2001:db8::7")
        XCTAssertEqual(result.family, .v6)
        XCTAssertFalse(result.place.contains("Wrong Region"))
        XCTAssertNotEqual(result.carrier, "Wrong ISP")
        XCTAssertEqual(outcome.attempts.map(\.source), [.ipinfo, .ipw])
        XCTAssertEqual(outcome.attempts.first?.error, .wrongFamily)
        XCTAssertEqual(result.provider, ExitSource.ipw.rawValue)
        XCTAssertNil(outcome.attempts.last?.error)
    }

    func testMalformedPrivateOrWrongFamilyResponsesFailClosed() async {
        for (family, invalid) in [(NetworkFamily.v4, "10.15.0.3"), (.v4, "192.168.50.2"),
                                  (.v4, "2001:db8::5"), (.v4, "999.999.999.999"), (.v6, "fd00::1"),
                                  (.v6, "::1"), (.v6, "198.51.100.4"), (.v6, "2001:db8:::1")] {
            let outcome = await ExitLookup.lookup(family) { source, _ in
                let body = source == .ipw ? invalid : "{\"ip\":\"\(invalid)\"}"
                return (200, Data(body.utf8))
            }
            XCTAssertNil(outcome.result, "Unexpected address accepted: \(invalid)")
            XCTAssertEqual(outcome.attempts.map(\.source), [.ipinfo, .ipw, .ipify])
            XCTAssertTrue(outcome.attempts.allSatisfy { $0.error != nil })
        }
    }

    func testCancellationStopsFallbackBeforeNextRequest() async {
        // Cancel inside an isolated child task. No timer or scheduling race is needed.
        let query = Task {
            await ExitLookup.lookup(.v4) { source, _ in
                XCTAssertEqual(source, .ipinfo, "No further request after cancellation")
                withUnsafeCurrentTask { $0?.cancel() }
                try Task.checkCancellation()
                return (200, Data(#"{"ip":"192.0.2.45"}"#.utf8))
            }
        }
        let outcome = await query.value
        XCTAssertTrue(query.isCancelled)
        XCTAssertNil(outcome.result)
        XCTAssertFalse(outcome.attempts.contains { $0.source != .ipinfo })
    }

    func testSystemNetworkRestrictionAndCancelledTransportStopImmediately() async {
        for code in [URLError.Code.dataNotAllowed, .cancelled] {
            let outcome = await ExitLookup.lookup(.v6) { source, _ in
                XCTAssertEqual(source, .ipinfo)
                throw URLError(code)
            }
            XCTAssertNil(outcome.result)
            if code == .cancelled {
                XCTAssertTrue(outcome.attempts.isEmpty)
            } else {
                XCTAssertEqual(outcome.attempts.map(\.error), [.blocked])
            }
        }
    }

    func testEquivalentIPv6SpellingsDoNotCreateFalseChanges() async throws {
        var history = NetworkExitHistory()
        for address in ["2001:0DB8:0000:0000:0000:0000:0000:0001", "2001:db8::1"] {
            let outcome = await ExitLookup.lookup(.v6) { _, _ in
                (200, Data("{\"ip\":\"\(address)\"}".utf8))
            }
            history.add(try XCTUnwrap(outcome.result))
        }
        XCTAssertEqual(history.entries.map(\.ip), ["2001:db8::1"])
    }

    func testFailedRefreshNeverReturnsPreviousSuccessfulAddress() async throws {
        let initial = await ExitLookup.lookup(.v4) { _, _ in
            (200, Data(#"{"ip":"203.0.113.7","city":"Previous City","org":"Previous ISP"}"#.utf8))
        }
        let first = try XCTUnwrap(initial.result)
        let failed = await ExitLookup.lookup(.v4) { _, _ in
            (200, Data("<html>Sign in to Wi-Fi</html>".utf8))
        }
        XCTAssertNil(failed.result)
        XCTAssertEqual(failed.attempts.map(\.source), [.ipinfo, .ipw, .ipify])
        let refreshed = await ExitLookup.lookup(.v4) { _, _ in
            (200, Data(#"{"ip":"203.0.113.8"}"#.utf8))
        }
        let last = try XCTUnwrap(refreshed.result)
        XCTAssertEqual(last.ip, "203.0.113.8")
        XCTAssertNotEqual(last.place, first.place)
        XCTAssertNotEqual(last.carrier, first.carrier)
    }
}

extension ExitLookupTests {
    func testOldExitHistoryRemainsReadable() throws {
        let legacy = Data(#"{"entries":[{"id":"00000000-0000-0000-0000-000000000001","family":"IPv4","date":0,"ip":"192.0.2.12","place":"—","carrier":"—"}]}"#.utf8)
        let history = try JSONDecoder().decode(NetworkExitHistory.self, from: legacy)
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertNil(history.entries.first?.provider)
    }
}
