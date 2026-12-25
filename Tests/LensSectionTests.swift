import XCTest
@testable import ToolboxCore

final class LensSectionTests: XCTestCase {
    private func section(_ source: String, _ format: String = "seq") throws -> LensSection {
        LensSection(try OpticsDocument.read(Data(source.utf8), extension: format))
    }

    func testSequentialSphericalAndConicProfilesAndGlassIntervals() throws {
        let result = try section("""
        RDM Y; DIM M
        SO 0 1e11
        S 10 3 N-BK7; CIR 4; STO
        S -10 5; CIR 4
        S 20 2 F2; CON; K -1; CIR EDG 4
        S 0 20; CIR 4
        SI 0 0
        """)
        XCTAssertEqual(result.profiles.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(result.profiles.map(\.vertex), [0, 3, 8, 10])
        XCTAssertEqual(result.elements.map(\.front), [1, 3])
        XCTAssertEqual(result.elements.map(\.back), [2, 4])
        XCTAssertEqual(result.elements.map(\.glass), ["N-BK7", "F2"])
        XCTAssertEqual(result.halfHeight, 4)
        XCTAssertNil(result.objectVertex)
        XCTAssertEqual(result.imageVertex, 30)
        XCTAssertFalse(result.imageIsOutsideFocus)
        XCTAssertEqual(result.maxX, 30)
        XCTAssertTrue(result.profiles[0].stop)
        let sphereEdge = try XCTUnwrap(result.profiles[0].points.last)
        XCTAssertEqual(sphereEdge.x, 10 - sqrt(84), accuracy: 1e-12)
        XCTAssertEqual(result.profiles[0].points.first?.y, -4)
        XCTAssertEqual(sphereEdge.y, 4)
        let conicEdge = try XCTUnwrap(result.profiles[2].points.last)
        XCTAssertEqual(conicEdge.x, 8.4, accuracy: 1e-12)
        XCTAssertTrue(result.profiles[3].points.allSatisfy { $0.x == 10 })
    }

    func testFocusFitsThirteenLensesWhileFullRangePreservesDistantConjugates() throws {
        let lenses = (0..<13).map { index in
            let front = 2 * index + 1
            let spacing = index == 12 ? 50000 : 2
            return """
            SURF \(front)
              CURV 0.02
              DIAM 4
              GLAS N-BK7
              DISZ 3
            SURF \(front + 1)
              CURV -0.02
              DIAM 4
              DISZ \(spacing)
            """
        }.joined(separator: "\n")
        let result = try section("""
        MODE SEQ
        UNIT MM
        SURF 0
          CURV 0
          DISZ 1000000
        \(lenses)
        SURF 27
          CURV 0
          DIAM 30
        """, "zmx")

        XCTAssertEqual(result.elements.count, 13)
        XCTAssertEqual(result.profiles.count, 27)
        XCTAssertTrue(result.profiles.last?.isImage == true)
        XCTAssertTrue(result.objectIsOutsideFocus)
        XCTAssertTrue(result.imageIsOutsideFocus)
        XCTAssertEqual(result.minX, 0)
        XCTAssertEqual(result.maxX, 63)
        XCTAssertEqual(result.halfHeight, 4)
        XCTAssertEqual(result.objectVertex, -1_000_000)
        XCTAssertEqual(result.imageVertex, 50_063)
        XCTAssertEqual(result.fullMinX, -1_000_000)
        XCTAssertEqual(result.fullMaxX, 50_063)
        XCTAssertEqual(result.fullHalfHeight, 30)
    }

    func testFocusStartsAtFirstGlassAndPreservesPrecedingPlanesInFullRange() throws {
        let result = try section("""
        RDM Y; DIM M
        SO 0 2
        S 0 1; CIR 6
        S 0 1; CIR 5; STO
        S 25 3 N-BK7; CIR 4
        S -25 5; CIR 4
        SI 0 0; CIR 4
        """)

        XCTAssertEqual(result.profiles.map(\.number), [1, 2, 3, 4, 5])
        XCTAssertEqual(result.focusedProfiles.map(\.number), [3, 4, 5])
        XCTAssertEqual(result.firstFocusedSurfaceNumber, 3)
        XCTAssertTrue(result.hasProfilesOutsideFocus)
        XCTAssertTrue(result.objectIsOutsideFocus)
        XCTAssertFalse(result.imageIsOutsideFocus)
        XCTAssertEqual(result.minX, 2)
        XCTAssertEqual(result.maxX, 10)
        XCTAssertEqual(result.halfHeight, 4)
        XCTAssertEqual(result.fullMinX, -2)
        XCTAssertEqual(result.fullHalfHeight, 6)
    }

    func testAirOnlySystemRetainsNearbyPlanesInFocus() throws {
        let result = try section("""
        RDM Y; DIM M
        SO 0 2
        S 0 3 AIR; CIR 4
        S 0 3; CIR 4; STO
        SI 0 0
        """)

        XCTAssertNil(result.firstFocusedSurfaceNumber)
        XCTAssertFalse(result.hasProfilesOutsideFocus)
        XCTAssertFalse(result.objectIsOutsideFocus)
        XCTAssertEqual(result.minX, -2)
        XCTAssertEqual(result.maxX, 6)
        XCTAssertEqual(result.focusedProfiles.map(\.number), [1, 2])
    }

    func testMissingAperturesAndUnsupportedSurfacesAreOmittedWithoutLosingKnownPositions() throws {
        let result = try section("""
        RDM Y; DIM M; EPD 10
        SO 0 60
        S 10 2 N-BK7; ASP; CIR 2
        S -10 4; CIR 2
        S 0 4; STO
        S 0 5; CIR 2
        S 0 5; ADE 15; CIR 2
        SI 0 0
        """)
        XCTAssertEqual(result.objectVertex, -60)
        XCTAssertNil(result.imageVertex)
        XCTAssertEqual(result.profiles.map(\.number), [2, 4])
        XCTAssertEqual(result.profiles.map(\.vertex), [2, 10])
        XCTAssertTrue(result.elements.isEmpty)
        XCTAssertTrue(result.notice?.contains("缺少有效半口径") == true)
        XCTAssertTrue(result.notice?.contains("坐标变换") == true)
    }

    func testZemaxImpossibleSagAndIntersectingElementsAreReported() throws {
        let result = try section("""
        MODE SEQ
        UNIT MM
        SURF 0
          CURV 0
          DISZ INFINITY
        SURF 1
          CURV 0.1
          DIAM 4
          GLAS BK7
          DISZ 1
        SURF 2
          CURV -0.1
          DIAM 4
          DISZ 2
        SURF 3
          CURV 1
          DIAM 2
          DISZ 2
        SURF 4
          CURV 0
        """, "zmx")
        XCTAssertEqual(result.profiles.map(\.number), [1, 2])
        XCTAssertTrue(result.elements.isEmpty)
        XCTAssertEqual(result.imageVertex, 5)
        XCTAssertTrue(result.notice?.contains("相交") == true)
        XCTAssertTrue(result.notice?.contains("几何无效") == true)
    }
}
