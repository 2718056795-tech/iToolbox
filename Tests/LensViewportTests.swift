import XCTest
@testable import ToolboxCore

final class LensViewportTests: XCTestCase {
    private let canvas = CGSize(width: 350, height: 180)
    private func sample() throws -> LensSection {
        LensSection(try OpticsDocument.read(Data("""
        RDM Y; DIM M
        SO 0 10000
        S 26 4 N-BK7; CIR 5; CIR EDG 6
        S -26 11; CIR 4; CIR EDG 6
        S 0 15; STO; CIR 3
        SI 0 0; CIR 5
        """.utf8), extension: "seq"))
    }

    func testEqualScaleAnchorAndBoundedPan() throws {
        let section = try sample()
        let view = try XCTUnwrap(LensViewport(section: section, size: canvas, fullRange: false))
        let center = view.point(15, 0)
        XCTAssertEqual(view.point(16, 0).x - center.x, center.y - view.point(15, 1).y, accuracy: 1e-10)
        let anchor = view.point(10, 1)
        let zoom = view.changed(by: 4, at: anchor)
        let enlarged = try XCTUnwrap(LensViewport(section: section, size: canvas, fullRange: false, transform: zoom))
        XCTAssertEqual(enlarged.point(10, 1).x, anchor.x, accuracy: 1e-8)
        XCTAssertEqual(enlarged.point(10, 1).y, anchor.y, accuracy: 1e-8)
        XCTAssertEqual(enlarged.changed(by: 0.1), LensViewport.Transform())
        XCTAssertEqual(enlarged.changed(by: 1e7).zoom, 20)
        for sign: CGFloat in [-1, 1] {
            let panned = enlarged.changed(drag: CGSize(width: 1e7 * sign, height: -1e7 * sign))
            let moved = try XCTUnwrap(LensViewport(section: section, size: canvas, fullRange: false, transform: panned))
            XCTAssertLessThanOrEqual(moved.point(0, 0).x, 16.0001)
            XCTAssertGreaterThanOrEqual(moved.point(30, 0).x, canvas.width - 16.0001)
            XCTAssertLessThanOrEqual(moved.point(15, 6).y, 16.0001)
            XCTAssertGreaterThanOrEqual(moved.point(15, -6).y, canvas.height - 16.0001)
        }
    }

    func testSelectsActualFaceAndStopEndsOnly() throws {
        let section = try sample()
        let view = try XCTUnwrap(LensViewport(section: section, size: canvas, fullRange: false))
        let profiles = section.focusedProfiles
        XCTAssertEqual(view.surface(at: view.point(4, 0), in: profiles), 2)
        XCTAssertEqual(view.surface(at: view.point(15, 3), in: profiles), 3)
        XCTAssertNil(view.surface(at: view.point(15, 0), in: profiles))
        XCTAssertNil(view.surface(at: view.point(23, 6), in: profiles))
    }

    func testDistantObjectAndImageSegmentsClipToEdgesWithoutDistortion() throws {
        let section = try sample()
        let view = try XCTUnwrap(LensViewport(section: section, size: canvas, fullRange: false))
        let ray = LensTrace.Ray(points: [.init(x: 0, y: 2), .init(x: 15, y: 0), .init(x: 10000, y: -10)],
                                slope: 0.01, pupil: 1, isChief: false)
        let path = view.rayPath(ray, objectVertex: section.objectVertex)
        XCTAssertEqual(path.count, 4)
        XCTAssertEqual(try XCTUnwrap(path.first).x, 0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(path.last).x, canvas.width, accuracy: 1e-9)
        XCTAssertTrue(path.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        let full = try XCTUnwrap(LensViewport(section: section, size: canvas, fullRange: true))
        XCTAssertGreaterThan(full.point(-10000, 0).x, 0)
        XCTAssertNil(LensViewport(section: section, size: .zero, fullRange: false))
    }
}
