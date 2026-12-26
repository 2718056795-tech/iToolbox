import XCTest
@testable import ToolboxCore

final class TabSlideTests: XCTestCase {
    func testLensFollowsTheFingerContinuouslyBeforeSnapping() {
        let slide = TabSlide(count: 3, selected: 0, start: 1.0 / 6, reversed: false)
        XCTAssertEqual(slide.position(at: 0.25), 0.25, accuracy: 1e-8)
        XCTAssertEqual(slide.target(at: 0.25), 0)
        XCTAssertEqual(slide.target(at: 0.5), 1)
        XCTAssertEqual(slide.position(at: 0.75), 1.75, accuracy: 1e-8)
        XCTAssertEqual(slide.target(at: 0.75), 2)
    }

    func testAnOffCentrePickupDoesNotJumpToTheNextTab() {
        let slide = TabSlide(count: 4, selected: 2, start: 0.74, reversed: false)
        XCTAssertEqual(slide.position(at: 0.74), 2)
        XCTAssertEqual(slide.target(at: 0.76), 2)
        XCTAssertEqual(slide.target(at: 0.99), 3)
        XCTAssertEqual(slide.target(at: 0.49), 1)
    }

    func testSwipeStartingOnAnUnselectedSegmentTracksDestination() {
        let slide = TabSlide(count: 4, selected: 0, start: 0.63, reversed: false)
        XCTAssertEqual(slide.position(at: 0.625), 2)
        XCTAssertEqual(slide.target(at: 0.875), 3)
        XCTAssertEqual(slide.target(at: 0.375), 1)
        XCTAssertEqual(slide.target(at: 0.125), 0)
    }

    func testVerticalScrollOrAmbiguousStartIsNotConsumed() {
        XCTAssertFalse(TabSlide.accepts(dx: 8, dy: -10))
        XCTAssertFalse(TabSlide.accepts(dx: 9, dy: 9))
        XCTAssertFalse(TabSlide.accepts(dx: 0, dy: 0))
        XCTAssertFalse(TabSlide.accepts(dx: .infinity, dy: 10))
        XCTAssertTrue(TabSlide.accepts(dx: -46, dy: 8))
        XCTAssertTrue(TabSlide.accepts(dx: 30, dy: -3))
    }

    func testRTLAndReverseScrubbing() {
        let slide = TabSlide(count: 3, selected: 0, start: 5.0 / 6, reversed: true)
        XCTAssertEqual(slide.target(at: 0.86), 0)
        XCTAssertEqual(slide.target(at: 0.50), 1)
        XCTAssertEqual(slide.target(at: 0.10), 2)
        XCTAssertEqual(slide.target(at: 0.80), 0)
    }

    func testOffscreenMotionAndSingleItemAreClamped() {
        for count in 1...6 {
            let slide = TabSlide(count: count, selected: 0, start: 0.5 / Double(count), reversed: false)
            XCTAssertEqual(slide.target(at: -100), 0)
            XCTAssertEqual(slide.target(at: 90), count - 1)
            for index in 0..<count {
                XCTAssertEqual(slide.target(at: (Double(index) + 0.5) / Double(count)), index)
            }
        }
    }

    func testFastReleaseCanAdvanceAShortDragThatWouldOtherwiseSnapBack() {
        let slide = TabSlide(count: 4, selected: 1, start: 0.49, reversed: false)
        XCTAssertEqual(slide.position(at: 0.545), 1.22, accuracy: 1e-8)
        XCTAssertEqual(slide.target(at: 0.545, velocity: 0.2), 1)
        XCTAssertEqual(slide.target(at: 0.545, velocity: 2), 2)
        XCTAssertEqual(slide.target(at: 0.435, velocity: -2), 0)
    }

    func testReleaseIgnoresJitterAndVelocityThatOpposesTheDrag() {
        let slide = TabSlide(count: 4, selected: 1, start: 0.375, reversed: false)
        XCTAssertEqual(slide.target(at: 0.405, velocity: 8), 1)
        XCTAssertEqual(slide.target(at: 0.43, velocity: -8), 1)
        XCTAssertEqual(slide.target(at: 0.55, velocity: -8), 2)
        XCTAssertEqual(slide.target(at: 0.43, velocity: .infinity), 1)
    }

    func testMomentumStaysWithinOneTabOfTheReleasePosition() {
        let slide = TabSlide(count: 6, selected: 0, start: 1.0 / 12, reversed: false)
        XCTAssertEqual(slide.target(at: 0.62, velocity: 0), 3)
        XCTAssertEqual(slide.target(at: 0.62, velocity: 100), 4)
        XCTAssertEqual(slide.target(at: 0.75, velocity: 100), 4)
        XCTAssertEqual(slide.target(at: 1, velocity: 100), 5)
    }

    func testMomentumUsesPhysicalVelocityInRightToLeftLayouts() {
        let slide = TabSlide(count: 4, selected: 1, start: 0.625, reversed: true)
        XCTAssertEqual(slide.target(at: 0.57, velocity: -2), 2)
        XCTAssertEqual(slide.target(at: 0.57, velocity: 2), 1)
        XCTAssertEqual(slide.target(at: 0.68, velocity: 2), 0)
    }

    func testSelectionWeightsBlendBetweenAdjacentTabs() {
        XCTAssertEqual(TabSlide.weight(for: 1, at: 1), 1)
        XCTAssertEqual(TabSlide.weight(for: 0, at: 1), 0)
        XCTAssertEqual(TabSlide.weight(for: 1, at: 1.25), 0.84375)
        XCTAssertEqual(TabSlide.weight(for: 2, at: 1.25), 0.15625)
        XCTAssertEqual(TabSlide.weight(for: 1, at: 1.5), 0.5)
        XCTAssertEqual(TabSlide.weight(for: 2, at: 1.5), 0.5)
        XCTAssertEqual(TabSlide.weight(for: 3, at: 1.5), 0)
        XCTAssertEqual(TabSlide.weight(for: 1, at: .nan), 0)
    }
}
