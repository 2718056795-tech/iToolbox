import XCTest
@testable import ToolboxCore

final class CADVisibilityTests: XCTestCase {
    func testPartAndAuxiliaryAreIndependentOfRaySelection() {
        var layers = CADVisibility()
        layers.set([0, 4], visible: false, total: 5)
        XCTAssertTrue(layers.showingAny([2, 3]))
        layers.set([2, 3], visible: false, total: 5)
        XCTAssertEqual(layers.hidden, [0, 2, 3, 4])
        layers.set([2, 3], visible: true, total: 5)
        XCTAssertEqual(layers.hidden, [0, 4])
        layers.showAll()
        XCTAssertEqual(layers, CADVisibility())
    }

    func testMixedGroupsAndRayOnlyModeKeepSomethingVisible() {
        var layers = CADVisibility()
        layers.set([2], visible: false, total: 5)
        XCTAssertTrue(layers.showingAny([2, 3]))
        layers.showOnly([2, 3], total: 5)
        XCTAssertEqual(layers.hidden, [0, 1, 4])
        XCTAssertFalse(layers.canHide([2, 3], total: 5))
        layers.set([2], visible: false, total: 5)
        layers.set([3], visible: false, total: 5)
        XCTAssertTrue(layers.showingAny([3]))
        layers.set([0, 1], visible: true, total: 5)
        XCTAssertTrue(layers.canHide([3], total: 5))
    }

    func testCurveOnlyModelsAndOutOfRangeRequests() {
        var layers = CADVisibility()
        layers.set([0], visible: false, total: 1)
        layers.showOnly([], total: 1)
        layers.showOnly([-1], total: 1)
        layers.set([2], visible: false, total: 1)
        XCTAssertEqual(layers, CADVisibility())
        layers.showOnly([1], total: 2)
        XCTAssertFalse(layers.canHide([1], total: 2))
        XCTAssertTrue(layers.showingAny([1]))
    }
}
