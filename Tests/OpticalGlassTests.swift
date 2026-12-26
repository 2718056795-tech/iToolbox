import XCTest
@testable import ToolboxCore

final class OpticalGlassTests: XCTestCase {
    private let dLine = 0.5875618

    func testSellmeierIndicesAndCodeVSpelling() throws {
        let schott = try XCTUnwrap(OpticalGlass.index(named: " nBk7_sChOtT ", wavelength: dLine))
        XCTAssertEqual(schott, 1.5168000345006, accuracy: 1e-12)
        XCTAssertEqual(OpticalGlass.index(named: "N-BK7", wavelength: dLine), schott)
        let cdgm = try XCTUnwrap(OpticalGlass.index(named: "HLAK2A_CDGM", wavelength: dLine))
        XCTAssertEqual(cdgm, 1.6921100317171, accuracy: 1e-12)
        let ohara = try XCTUnwrap(OpticalGlass.index(named: "S-BSL7_OHARA", wavelength: dLine))
        XCTAssertEqual(ohara, 1.5163299247610, accuracy: 1e-12)
    }

    func testPolynomialCoefficientsUseTheRecordedExponents() throws {
        let hoya = try XCTUnwrap(OpticalGlass.index(named: "E-F2_HOYA", wavelength: 0.4861327))
        XCTAssertEqual(hoya, 1.6321032057118, accuracy: 1e-12)
        let sumita = try XCTUnwrap(OpticalGlass.index(named: "KBK7_SUMITA", wavelength: 0.6562725))
        XCTAssertEqual(sumita, 1.5138517403410, accuracy: 1e-12)
    }

    func testAmbiguousNamesRequireACatalog() throws {
        XCTAssertNil(OpticalGlass.index(named: "F2", wavelength: dLine))
        let schott = try XCTUnwrap(OpticalGlass.index(named: "F2_SCHOTT", wavelength: dLine))
        let hikari = try XCTUnwrap(OpticalGlass.index(named: "F2_HIKARI", wavelength: dLine))
        let cdgm = try XCTUnwrap(OpticalGlass.index(named: "F2_CDGM", wavelength: dLine))
        XCTAssertEqual(schott, 1.6200401372463, accuracy: 1e-12)
        XCTAssertEqual(hikari, 1.6200399216875, accuracy: 1e-12)
        XCTAssertEqual(cdgm, 1.6129286226450, accuracy: 1e-12)
        XCTAssertNil(OpticalGlass.index(named: "F2_UNKNOWN", wavelength: dLine))
        XCTAssertNil(OpticalGlass.index(named: "F2_", wavelength: dLine))
        XCTAssertNil(OpticalGlass.index(named: "BK7", wavelength: dLine))
    }

    func testCatalogRangeIsInclusiveAndNoExtrapolationOccurs() {
        XCTAssertNotNil(OpticalGlass.index(named: "N-BK7", wavelength: 0.3))
        XCTAssertNotNil(OpticalGlass.index(named: "N-BK7", wavelength: 2.5))
        for wavelength in [(0.3).nextDown, (2.5).nextUp, 0, -dLine, .nan, .infinity, 587.5618] {
            XCTAssertNil(OpticalGlass.index(named: "N-BK7", wavelength: wavelength))
        }
    }
}
