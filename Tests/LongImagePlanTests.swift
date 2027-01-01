import Foundation
import XCTest
@testable import ToolboxCore

final class LongImagePlanTests: XCTestCase {
    func testDefaultOneFileAndOptInAtBoundary() throws {
        let page = CGSize(width: 2, height: 3)
        let input = Array(repeating: page, count: 12)
        XCTAssertThrowsError(try LongImagePlan(input, split: false)) {
            XCTAssertEqual($0 as? LongImagePlan.Issue, .splitRequired)
        }
        let multiple = try LongImagePlan(input, split: true)
        XCTAssertEqual(multiple.parts, [.init(indices: 0..<11, height: 19_800), .init(indices: 11..<12, height: 1_800)])
        let exact = try LongImagePlan([.init(width: 1200, height: 20000)], split: false)
        XCTAssertEqual(exact.parts, [.init(indices: 0..<1, height: 20000)])
    }

    func testDoesNotCutInsideOneLongPage() {
        for option in [false, true] {
            XCTAssertThrowsError(try LongImagePlan([.init(width: 1, height: 1),.init(width: 1200, height: 20001)], split: option)) {
                XCTAssertEqual($0 as? LongImagePlan.Issue, .oversizedPage(1))
            }
            XCTAssertThrowsError(try LongImagePlan([], split: option))
            for bad in [CGFloat.nan, CGFloat.infinity, -CGFloat.infinity, 0, -1] {
                XCTAssertThrowsError(try LongImagePlan([.init(width: bad, height: 2)], split: option))
                XCTAssertThrowsError(try LongImagePlan([.init(width: 2, height: bad)], split: option))
            }
        }
    }

    func testDeterministicOrderAndCoverageForManyMixedPageBatches() throws {
        for count in [1, 2, 10, 50, 101, 200, 500] {
            for variant in 0..<32 {
                let sizes: [CGSize] = (0..<count).map { index in
                    let w = (index * 137 + variant * 11) % 3000 + 600
                    let h = (index * 251 + variant * 23) % 5000 + 50
                    return CGSize(width: w, height: h)
                }
                let plan = try LongImagePlan(sizes, split: true)
                XCTAssertEqual(plan.parts.flatMap(\.indices), Array(sizes.indices))
                for part in plan.parts {
                    XCTAssertFalse(part.indices.isEmpty)
                    XCTAssertLessThanOrEqual(part.height, LongImagePlan.limit)
                    XCTAssertEqual(part.height, plan.heights[part.indices].reduce(0, +))
                    if part.indices.upperBound < count {
                        XCTAssertGreaterThan(part.height + plan.heights[part.indices.upperBound], LongImagePlan.limit)
                    }
                }
            }
        }
    }
}
