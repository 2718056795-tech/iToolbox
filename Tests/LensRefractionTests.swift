import XCTest
@testable import ToolboxCore

final class LensRefractionTests: XCTestCase {
    func testSnellAtAnObliquePlanarInterfaceAndItsReciprocal() throws {
        let face = LensRefraction.Face(
            surface: .init(number: 1, radius: .infinity), vertex: 2, nIn: 1, nOut: 1.52
        )
        let hit = try XCTUnwrap(face.hit(at: 3))
        let incident = 37 * Double.pi / 180
        let slope = try XCTUnwrap(face.refract(tan(incident), at: hit, backwards: false))
        XCTAssertEqual(1.52 * sin(atan(slope)), sin(incident), accuracy: 1e-12)
        XCTAssertLessThan(slope, tan(incident))
        let reciprocalSlope = try XCTUnwrap(face.refract(slope, at: hit, backwards: true))
        XCTAssertEqual(reciprocalSlope, tan(incident), accuracy: 1e-12)
        XCTAssertNil(face.refract(1, at: hit, backwards: true))
    }

    func testSphereIntersectionSelectsTheVertexBranchAndLocalNormal() throws {
        let face = LensRefraction.Face(
            surface: .init(number: 1, radius: 12), vertex: 2, nIn: 1, nOut: 1.6
        )
        let incoming = LensSection.Point(x: -3, y: 5)
        let hit = try XCTUnwrap(face.intersect(from: incoming, slope: 0, backwards: false))
        XCTAssertEqual(hit.position.x, 14 - sqrt(119), accuracy: 1e-11)
        XCTAssertEqual(hit.position.y, 5, accuracy: 1e-12)
        XCTAssertNil(face.intersect(from: incoming, slope: 0, backwards: true))
        XCTAssertNil(face.intersect(from: .init(x: -3, y: 13), slope: 0, backwards: false))

        let normalAngle = -asin(5.0 / 12)
        let expectedSlope = tan(normalAngle + asin(sin(-normalAngle) / 1.6))
        let slope = try XCTUnwrap(face.refract(0, at: hit, backwards: false))
        XCTAssertEqual(slope, expectedSlope, accuracy: 1e-12)
        XCTAssertLessThan(slope, 0)
    }

    func testAsphereIntersectionAndNormalWithIndependentPolynomial() throws {
        let face = LensRefraction.Face(
            surface: .init(number: 1, radius: .infinity, evenAsphereCoefficients: [0.007, -0.0002]),
            vertex: 1, nIn: 1, nOut: 1.5
        )
        let expectedX = 1.0248  // 1 + 0.007 × 2² − 0.0002 × 2⁴
        let expectedDerivative = 0.0216
        let slope = 0.25
        let origin = LensSection.Point(x: -3, y: 2 - (expectedX + 3) * slope)
        let hit = try XCTUnwrap(face.intersect(from: origin, slope: slope, backwards: false))
        XCTAssertEqual(hit.position.x, expectedX, accuracy: 1e-10)
        XCTAssertEqual(hit.position.y, 2, accuracy: 1e-10)
        XCTAssertEqual(hit.derivative, expectedDerivative, accuracy: 1e-10)
        XCTAssertEqual(face.axialCurvature, 0.014, accuracy: 1e-12)
    }
}
