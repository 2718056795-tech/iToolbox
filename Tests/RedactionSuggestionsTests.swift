import Foundation
import XCTest
@testable import ToolboxCore

final class RedactionSuggestionsTests: XCTestCase {
    // Synthetic values. 990000 is not an address check. Never identify
    // a person, bank or issuer from a matched number.
    func testMasksByDefaultAndPreservesExactSourceSpellingOnConfirmation() throws {
        let id = "９９００００ ２００００２２９ ０００１"
        let phone = "＋８６ １３１－００００－００００"
        let card = "4111 1111 1111 1111"
        var result = RedactionSuggestions()
        try result.consider("😀 证件 \(id)，电话 \(phone)，卡号 \(card)", page: 3)
        XCTAssertEqual(result.items.map(\.kind), [.mainlandID, .mobile, .card])
        XCTAssertEqual(result.items.map(\.page), [3,3,3])
        XCTAssertTrue(result.items.allSatisfy { $0.display.contains("••••") })
        XCTAssertFalse(result.items.contains { $0.display.contains("20000229") })
        XCTAssertEqual(try result.adding([0,2], to: "manual"), "manual\n\(id)\n\(card)")
        XCTAssertEqual(try result.adding([1], to: phone), phone)
    }

    func testNonMatchesAndChecksDoNotTurnIntoKeywordHits() throws {
        var result = RedactionSuggestions()
        let invalid = ["990000200002290002", "990000200102290001", "4111111111111112",
                       "1612345", "4123456789012345678901234567", "B13100000000X", "111 1234 5678"]
        try result.consider(invalid.joined(separator: "\n"), page: 1)
        XCTAssertEqual(result.items.count, 0)
        XCTAssertEqual(result.checkedPages, 1)
    }

    func testDuplicatesSkippedPagesLimitAndExistingPhrases() throws {
        var result = RedactionSuggestions()
        try result.consider(nil, page: 1)
        try result.consider(" ", page: 2)
        try result.consider(String(repeating: "A", count: RedactionSuggestions.pageLimit + 1), page: 3)
        try result.consider("13100000000\n13100000000", page: 4)
        try result.consider("13100000000", page: 5)
        XCTAssertEqual(result.skipped, [1,2,3])
        XCTAssertEqual(result.checkedPages, 2)
        XCTAssertEqual(result.items.first?.page, 4)
        XCTAssertEqual(result.items.first?.occurrences, 3)
        try result.consider((1...90).map { String(13_100_000_000 + $0) }.joined(separator: "\n"), page: 6)
        XCTAssertTrue(result.truncated)
        XCTAssertEqual(result.items.count, RedactionSuggestions.limit)
        XCTAssertThrowsError(try result.adding(Set(0..<20), to: "one previous phrase"))
        XCTAssertEqual(try result.adding([], to: "one previous phrase"), "one previous phrase")
        try result.consider("Another", page: 7)
        XCTAssertEqual(result.skipped.last, 7)
    }

    func testCancellationStopsBeforeAnyNewPage() async throws {
        let task = Task {
            var result = RedactionSuggestions()
            withUnsafeCurrentTask { $0?.cancel() }
            try result.consider("13100000000", page: 1)
        }
        do { try await task.value; XCTFail("accepted a cancelled scan") }
        catch { XCTAssertTrue(error is CancellationError) }
    }
}
