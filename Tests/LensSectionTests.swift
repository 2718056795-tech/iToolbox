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

    func testUnequalClearAperturesUseLargestRadiusForSharedRim() throws {
        let result = try section("""
        RDM Y; DIM M
        SO 0 1e11
        S 20 5 N-BK7; CIR 4; STO
        S -24 3; CIR 6
        S 0 1; CIR 3; STO
        SI 0 0
        """)

        let front = result.profiles[0]
        let back = result.profiles[1]
        let stop = result.profiles[2]
        let element = try XCTUnwrap(result.elements.first)
        let edge = try XCTUnwrap(front.stopOpening?.upper)
        XCTAssertEqual(edge.x, 20 - sqrt(384), accuracy: 1e-12)
        XCTAssertEqual(edge.y, 4)
        XCTAssertEqual(front.points.last?.y, 4)
        XCTAssertEqual(front.rimPoints.last?.y, 6)
        XCTAssertEqual(front.rimPoints.last?.x, edge.x)
        XCTAssertEqual(back.rimPoints.last?.y, 6)
        XCTAssertEqual(element.outline.map(\.y), front.rimPoints.map(\.y) + back.rimPoints.reversed().map(\.y))
        XCTAssertEqual(result.halfHeight, 6)
        XCTAssertFalse(front.isStandaloneStop)
        XCTAssertTrue(stop.isStandaloneStop)
        XCTAssertEqual(stop.stopOpening?.upper.y, 3)
        XCTAssertEqual(stop.stopOpening?.lower.y, -3)
    }

    func testDeclaredMechanicalRimsRetainTheirIndividualRadii() throws {
        let result = try section("""
        RDM Y; DIM M
        SO 0 3
        S 0 5 N-BK7; CIR 3; CIR EDG 5
        S 0 4; CIR 4; CIR EDG 6
        S 0 4; CIR EDG 7; STO
        SI 0 0
        """)

        let front = result.profiles[0]
        let back = result.profiles[1]
        let stop = result.profiles[2]
        let outline = try XCTUnwrap(result.elements.first).outline
        XCTAssertEqual(front.clearOpening?.upper.y, 3)
        XCTAssertEqual(back.clearOpening?.upper.y, 4)
        XCTAssertEqual(outline[front.rimPoints.count - 1].y, 5)
        XCTAssertEqual(outline[front.rimPoints.count].y, 6)
        XCTAssertEqual(outline[front.rimPoints.count].x, 5)
        XCTAssertEqual(stop.rimPoints.last?.y, 7)
        XCTAssertNil(stop.stopOpening)
        XCTAssertTrue(stop.isStandaloneStop)
    }

    func testExplicitZemaxOpeningKeepsNominalCurvatureAndMechanicalShoulder() throws {
        let result = try section("""
        MODE SEQ
        UNIT MM
        SURF 0
          CURV 0
          DISZ INFINITY
        SURF 1
          CURV 0.05
          DISZ 5
          GLAS N-BK7
          STOP
          DIAM 5
          MEMA 6
          CLAP 0 3 0
        SURF 2
          CURV 0
          DIAM 5
          MEMA 6
          DISZ 2
        SURF 3
          CURV 0
        """, "zmx")

        let front = result.profiles[0]
        let opening = try XCTUnwrap(front.stopOpening)
        let nominal = try XCTUnwrap(front.rimPoints.first { $0.y == 5 })
        let rim = try XCTUnwrap(front.rimPoints.last)
        XCTAssertEqual(opening.upper.y, 3)
        XCTAssertEqual(opening.upper.x, 20 - sqrt(391), accuracy: 1e-12)
        XCTAssertEqual(front.rimPoints.first { $0.y == 3 }?.x, opening.upper.x)
        XCTAssertEqual(nominal.x, 20 - sqrt(375), accuracy: 1e-12)
        XCTAssertEqual(rim.y, 6)
        XCTAssertEqual(rim.x, nominal.x)
        XCTAssertEqual(result.elements.count, 1)
    }

    func testCementedElementsShareOneContinuousInterface() throws {
        let result = try section("""
        RDM Y; DIM M
        SO 0 3
        S 0 5 N-BK7; CIR 4
        S 25 5 F2; CIR 3
        S 0 4; CIR 7
        SI 0 0
        """)

        XCTAssertEqual(result.elements.count, 2)
        let interface = result.profiles[1].rimPoints
        XCTAssertEqual(interface.last?.y, 7)
        XCTAssertEqual(result.profiles[1].clearOpening?.upper.y, 3)
        XCTAssertEqual(result.elements[0].outline.suffix(interface.count).map(\.x), interface.reversed().map(\.x))
        XCTAssertEqual(result.elements[1].outline.prefix(interface.count).map(\.x), interface.map(\.x))
        XCTAssertEqual(result.elements[0].outline.suffix(interface.count).map(\.y), interface.reversed().map(\.y))
        XCTAssertEqual(result.elements[1].outline.prefix(interface.count).map(\.y), interface.map(\.y))
    }

    func testNearbyOversizedImageDoesNotShrinkFocusedGlass() throws {
        let result = try section("""
        RDM Y; DIM M
        SO 0 3
        S 0 3 N-BK7; CIR 4
        S 0 3; CIR 4
        SI 0 0; CIR 100
        """)

        XCTAssertEqual(result.focusedProfiles.map(\.number), [1, 2])
        XCTAssertEqual(result.profiles.map(\.number), [1, 2, 3])
        XCTAssertTrue(result.imageIsOutsideFocus)
        XCTAssertEqual(result.halfHeight, 4)
        XCTAssertEqual(result.fullHalfHeight, 100)
        XCTAssertEqual(result.imageVertex, 6)
    }

    func testGlassIsOmittedWhenTheSlopedMechanicalEdgeCrossesALargerFace() throws {
        let result = try section("""
        RDM Y; DIM M
        SO 0 3
        S 0 0.1 N-BK7; CIR 1; CIR EDG 1
        S 5 4; CIR 5; CIR EDG 5
        SI 0 0
        """)

        XCTAssertEqual(result.profiles.count, 2)
        XCTAssertTrue(result.elements.isEmpty)
        XCTAssertTrue(result.notice?.contains("相交") == true)
    }

    func testMissingAperturesAndUnsupportedSurfacesAreOmittedWithoutLosingKnownPositions() throws {
        let result = try section("""
        RDM Y; DIM M; EPD 10
        SO 0 60
        S 10 2 N-BK7; CYL; CIR 2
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
