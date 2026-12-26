import XCTest
@testable import ToolboxCore

final class LensAsphereTests: XCTestCase {
    private func section(_ coefficients: String) throws -> LensSection {
        let text = """
        MODE SEQ
        UNIT MM
        SURF 0
          CURV 0
          DISZ INFINITY
        SURF 1
          TYPE EVENASPH
          CURV 0.1
          CONI -1
          \(coefficients)
          DIAM 2
          GLAS BK7
          DISZ 3
        SURF 2
          TYPE STANDARD
          CURV 0
          DIAM 2
          DISZ 8
        SURF 3
          CURV 0
          DISZ 0
        """
        return LensSection(try OpticsDocument.read(Data(text.utf8), extension: "zmx"))
    }

    func testPolynomialDepartureUsesPhysicalHeightAndUnspecifiedTermsAreZero() throws {
        let model = try section("PARM 1 0.02\n  PARM 3 -1D-4")
        let face = try XCTUnwrap(model.profiles.first { $0.number == 1 })
        // Paraboloid at y=2: r²/(2R) + 0.02r² - 0.0001r⁶.
        XCTAssertEqual(try XCTUnwrap(face.points.last).x, 0.2736, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(face.points.first).x, 0.2736, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(face.points.first { $0.y == 0 }).x, 0, accuracy: 1e-12)
        XCTAssertEqual(model.elements.count, 1)
    }

    func testInvalidPolynomialCannotMasqueradeAsBaseConic() throws {
        for coefficients in ["PARM 2 invalid", "PARM 2 1.7e308"] {
            let model = try section(coefficients)
            XCTAssertFalse(model.profiles.contains { $0.number == 1 })
            XCTAssertTrue(model.elements.isEmpty)
            XCTAssertTrue(model.profiles.contains { $0.number == 2 })
        }
    }
}
