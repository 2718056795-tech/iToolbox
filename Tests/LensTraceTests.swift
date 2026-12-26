import XCTest
@testable import ToolboxCore

final class LensTraceTests: XCTestCase {
    func testRealImageHeightFindsTheChiefRayThroughTheActualStop() throws {
        let slope = 0.35
        let inGlass = tan(asin(sin(atan(slope)) / 1.53))
        let imageHeight = 5 * inGlass + 10 * slope
        let traced = try zemax("""
        FTYP 3
        YFLN \(imageHeight)
        SURF 0
          CURV 0
          DISZ INFINITY
        SURF 1
          CURV 0
          STOP
          CLAP 0 2 0
          GLAS TEST-GLASS 1 0 1.53 0
          DISZ 5
        SURF 2
          CURV 0
          DIAM 7
          DISZ 10
        SURF 3
          CURV 0
          DIAM 12
        """)

        XCTAssertEqual(traced.stopNumber, 1)
        XCTAssertEqual(traced.rayCount, 3)
        let chief = try XCTUnwrap(traced.fans.first?.rays.first(where: \.isChief))
        guard chief.points.count == 3 else { return XCTFail("Expected both interfaces and the image plane") }
        XCTAssertEqual(chief.pupil, 0)
        XCTAssertEqual(chief.points[0].y, 0, accuracy: 1e-12)
        XCTAssertEqual(chief.points[1].y, 5 * inGlass, accuracy: 1e-9)
        XCTAssertEqual(chief.points[2].y, imageHeight, accuracy: 1e-9)
        XCTAssertEqual(chief.slope, slope, accuracy: 1e-9)
    }

    func testFiniteObjectHeightUsesTheSameObjectPointForEveryRay() throws {
        let traced = try zemax("""
        FTYP 1
        YFLN 3
        SURF 0
          CURV 0
          DISZ 75
        SURF 1
          CURV .04
          DIAM 11
          GLAS TEST-GLASS 1 0 1.57 0
          DISZ 6
        SURF 2
          CURV 0
          STOP
          DIAM 2
          DISZ 25
        SURF 3
          CURV 0
          DIAM 14
        """)

        let rays = try XCTUnwrap(traced.fans.first).rays
        XCTAssertEqual(traced.stopNumber, 2)
        XCTAssertEqual(rays.map(\.pupil).sorted(), [-1, 0, 1])
        for ray in rays {
            guard ray.points.count == 3 else { return XCTFail("Expected both interfaces and the image plane") }
            let front = ray.points[0]
            let objectHeight = front.y - (front.x + 75) * ray.slope
            XCTAssertEqual(objectHeight, 3, accuracy: 2e-8)
            XCTAssertEqual(front.x, 25 - sqrt(625 - front.y * front.y), accuracy: 1e-11)
            XCTAssertEqual(ray.points[1].y, 2 * ray.pupil, accuracy: 1e-12)
        }
    }

    func testExplicitApertureClipsTheFanInsideTheMechanicalEdge() throws {
        for (nominal, clear) in [(4.0, 1.75), (1.75, 4.25)] {
            let traced = try zemax(planeTrain(secondAperture: "DIAM \(nominal)\n  CLAP 0 \(clear) 0\n  MEMA 6"))
            let rays = try XCTUnwrap(traced.fans.first).rays
            XCTAssertEqual(rays.count, 3)
            XCTAssertEqual(rays.filter(\.isChief).count, 1)
            for ray in rays where !ray.isChief {
                let hit = try XCTUnwrap(ray.points.dropFirst().first)
                let height = abs(hit.y)
                XCTAssertGreaterThan(height, clear - 0.005)
                XCTAssertLessThanOrEqual(height, clear + 1e-7)
                XCTAssertLessThan(abs(ray.pupil), 1)
            }
        }
    }

    func testUnsupportedSurfaceAndOutOfPlaneFieldDoNotYieldMeridionalRays() throws {
        let unsupported = try zemax(planeTrain(secondAperture: "SQAP 4 2 0"))
        XCTAssertTrue(unsupported.fans.isEmpty)
        XCTAssertNil(unsupported.stopNumber)
        XCTAssertFalse(unsupported.notes.isEmpty)

        let outsideSection = try zemax("FTYP 0\nXFLN 2\nYFLN 0\n" + planeTrain(secondAperture: "DIAM 5"))
        XCTAssertTrue(outsideSection.fans.isEmpty)
        XCTAssertEqual(outsideSection.stopNumber, 1)
    }

    func testZemaxMicronsAndCodeVNanometresSelectTheSameReference() throws {
        let zmx = try zemax("""
        WAVM 1 0.6562725 1
        WAVM 2 0.4861327 1
        PWAV 2
        FTYP 0
        YFLN 12
        SURF 0
          CURV 0
          DISZ INF
        SURF 1
          CURV 0
          GLAS TEST-GLASS 1 0 1.58 48
          STOP
          DIAM 2
          DISZ 15
        SURF 2
          CURV 0
          DIAM 8
        """)
        let baseSEQ = """
        RDM Y; DIM M; WL 656.2725 486.1327; YAN 12
        SO 0 INF; S 0 15 580.480; STO; CIR 2; SI 0 0; CIR 8
        """
        let blue = try trace(baseSEQ + "\nREF 2", format: "seq")
        let red = try trace(baseSEQ + "\nREF 1", format: "seq")
        XCTAssertEqual(zmx.wavelength, 0.4861327, accuracy: 1e-12)
        XCTAssertEqual(blue.wavelength, zmx.wavelength, accuracy: 1e-12)
        XCTAssertEqual(red.wavelength, 0.6562725, accuracy: 1e-12)
        let zemaxHeight = try chiefImageHeight(zmx)
        let blueHeight = try chiefImageHeight(blue)
        let redHeight = try chiefImageHeight(red)
        XCTAssertEqual(blueHeight, zemaxHeight, accuracy: 1e-10)
        XCTAssertLessThan(blueHeight, redHeight)
    }

    func testEvenAsphereBendsAnAxialMarginalRay() throws {
        let traced = try zemax("""
        FTYP 0
        YFLN 0
        SURF 0
          CURV 0
          DISZ INF
        SURF 1
          TYPE EVENASPH
          CURV 0
          PARM 2 .002
          STOP
          DIAM 2
          GLAS TEST-GLASS 1 0 1.5 0
          DISZ 15
        SURF 2
          CURV 0
          DIAM 7
        """)
        let ray = try XCTUnwrap(traced.fans.first?.rays.first { $0.pupil == 1 })
        let sag = 0.002 * pow(2.0, 4)
        let normal = -atan(4 * 0.002 * pow(2.0, 3))
        let expected = 2 + (15 - sag) * tan(normal + asin(sin(-normal) / 1.5))
        XCTAssertEqual(ray.slope, 0, accuracy: 1e-12)
        XCTAssertEqual(ray.points.first?.x ?? .nan, sag, accuracy: 1e-12)
        XCTAssertEqual(ray.points.last?.y ?? .nan, expected, accuracy: 1e-10)
    }

    func testRayAimingUsesModeAfterReservedField() throws {
        for mode in [0, 1, 2] {
            let source = "MODE SEQ\nUNIT MM\nRAIM 0 \(mode) 1 1 0\nENPD 4\n" + planeTrain(secondAperture: "DIAM 6")
            let file = try OpticsDocument.read(Data(source.utf8), extension: "zmx")
            XCTAssertEqual(file.rayAiming?.rawValue, mode)
            let rays = LensTrace(file)
            XCTAssertEqual(rays.rayCount, 3)
            let edge = try XCTUnwrap(rays.fans.first?.rays.last?.points.first)
            XCTAssertEqual(edge.y, mode == 0 ? 2 : 5, accuracy: 1e-7)
            let indicator = ["近轴入瞳", "近轴光线瞄准", "实际光线瞄准"][mode]
            XCTAssertTrue(rays.notes.contains(where: { $0.contains(indicator) }))
        }
    }

    func testFNumberUsesParaxialPowerAndRealSurfaceIntersections() throws {
        let result = try zemax("""
        RAIM 0 0 1
        FNUM 5 1
        FTYP 3
        YFLN 2
        SURF 0
          CURV 0
          DISZ INF
        SURF 1
          CURV .05
          DISZ 4
          DIAM 7
          GLAS TEST 1 0 1.5 0
        SURF 2
          CURV 0
          STOP
          DIAM 7
          DISZ 35
        SURF 3
          CURV 0
          DIAM 9
        """)
        let rays = try XCTUnwrap(result.fans.first).rays
        XCTAssertEqual(rays.count, 3)
        XCTAssertEqual(try chiefImageHeight(result), 2, accuracy: 1e-8)
        // EFL of the plano-convex singlet = 40. Entrance pupil radius = 40/(2*5).
        let position = (4.0 / 1.5) / (1 - 4.0 / 1.5 / 40)
        for ray in rays {
            let p = try XCTUnwrap(ray.points.first)
            XCTAssertEqual(p.y + (position - p.x) * ray.slope, 4 * ray.pupil, accuracy: 1e-8)
        }
    }

    func testNarrowOffAxisWindowCanPassRaysEvenWhenCenterIsBlocked() throws {
        let field = atan(0.3075) * 180 / Double.pi
        let result = try zemax("FTYP 0\nYFLN \(field)\n" + planeTrain(secondAperture: "DIAM 0.01"))
        let rays = try XCTUnwrap(result.fans.first).rays
        XCTAssertEqual(rays.count, 3)
        XCTAssertTrue(rays.allSatisfy { !$0.isChief && abs($0.points[1].y) <= 0.010001 })
    }

    func testStopCannotAdmitRaysOutsideItsOwnMechanicalRadius() throws {
        let source = planeTrain(secondAperture: "DIAM 6")
            .replacingOccurrences(of: "DIAM 5", with: "DIAM 5\n  MEMA 2")
        let rays = try XCTUnwrap(zemax(source).fans.first).rays
        XCTAssertEqual(rays.count, 3)
        XCTAssertEqual(try XCTUnwrap(rays.last?.points.first).y, 2, accuracy: 1e-4)
    }

    func testObjectMustPrecedeFirstHitAndUnknownGlassIsNotAir() throws {
        let train = """
        SURF 0
          CURV 0
          DISZ 0.3
        SURF 1
          TYPE EVENASPH
          PARM 1 -0.4
          CURV 0
          STOP
          DIAM 2
          DISZ 0.2
        SURF 2
          CURV 0
          DIAM 20
        """
        let rays = try XCTUnwrap(zemax(train).fans.first).rays
        XCTAssertTrue(rays.allSatisfy { ($0.points.first?.x ?? -.infinity) >= -0.3 })
        let unknown = try zemax(train.replacingOccurrences(of: "STOP", with: "STOP\n  GLAS UNKNOWN-GLASS"))
        XCTAssertEqual(unknown.rayCount, 0)
        XCTAssertTrue(unknown.notes.first?.contains("折射率") == true)
    }

    private func planeTrain(secondAperture: String) -> String {
        """
        SURF 0
          CURV 0
          DISZ INF
        SURF 1
          CURV 0
          STOP
          DIAM 5
          DISZ 4
        SURF 2
          CURV 0
          \(secondAperture)
          DISZ 6
        SURF 3
          CURV 0
          DIAM 8
        """
    }

    private func zemax(_ source: String) throws -> LensTrace {
        try trace("MODE SEQ\nUNIT MM\n" + source, format: "zmx")
    }

    private func trace(_ source: String, format: String) throws -> LensTrace {
        LensTrace(try OpticsDocument.read(Data(source.utf8), extension: format))
    }

    private func chiefImageHeight(_ trace: LensTrace) throws -> Double {
        try XCTUnwrap(trace.fans.first?.rays.first(where: \.isChief)?.points.last).y
    }
}
