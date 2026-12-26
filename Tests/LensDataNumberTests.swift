import XCTest
@testable import ToolboxCore

final class LensDataNumberTests: XCTestCase {
    func testCompactUsesSignificantDigitsWithoutTrailingDecimalZeros() {
        XCTAssertEqual(LensDataNumber.compact(12.3400001), "12.34")
        XCTAssertEqual(LensDataNumber.compact(-52.123456789), "-52.123")
        XCTAssertEqual(LensDataNumber.compact(1.567800031, digits: 7), "1.5678")
        XCTAssertEqual(LensDataNumber.compact(12345), "12345")
        XCTAssertEqual(LensDataNumber.compact(123456, digits: 6), "123456")
        XCTAssertEqual(LensDataNumber.compact(123456), "1.2346e5")
        XCTAssertEqual(LensDataNumber.compact(99999.999), "1e5")
        XCTAssertEqual(LensDataNumber.compact(1.23456789, digits: Int.min), "1")
        XCTAssertEqual(LensDataNumber.compact(1.23456789, digits: Int.max), "1.23456789")
    }

    func testCompactUsesScientificNotationForNonzeroExtremeMagnitudes() {
        XCTAssertEqual(LensDataNumber.compact(-0.0000123456789), "-1.2346e-5")
        XCTAssertEqual(LensDataNumber.compact(0.0001), "0.0001")
        for value in [Double.leastNonzeroMagnitude, -Double.leastNonzeroMagnitude] {
            let compact = LensDataNumber.compact(value)
            XCTAssertTrue(compact.hasSuffix("e-324"))
            XCTAssertEqual(Double(compact), value)
        }
        let largest = LensDataNumber.compact(-Double.greatestFiniteMagnitude)
        XCTAssertTrue(largest.hasPrefix("-1.7977"))
        XCTAssertTrue(largest.hasSuffix("e308"))
    }

    func testOpticalSpecialValuesShareExistingSymbols() {
        for value: Double? in [nil, .infinity, -.infinity] {
            XCTAssertEqual(LensDataNumber.compact(value), OpticsDocument.number(value))
            XCTAssertEqual(LensDataNumber.precise(value), OpticsDocument.number(value))
        }
        XCTAssertEqual(LensDataNumber.compact(-0.0), "0")
        XCTAssertEqual(LensDataNumber.precise(-0.0), "0")
        XCTAssertEqual(LensDataNumber.compact(.nan), "NaN")
        XCTAssertEqual(LensDataNumber.precise(.nan), "NaN")
    }

    func testPreciseRoundTripsFiniteValuesAndOmitsIntegerFraction() {
        let values = [
            52.12345678901234, -0.000000813240862934172,
            (1.0).nextUp, 12.0, -1250.0, 1e20, 1e-200,
            Double.leastNonzeroMagnitude, -Double.leastNormalMagnitude, Double.greatestFiniteMagnitude
        ]
        for value in values {
            XCTAssertEqual(Double(LensDataNumber.precise(value))?.bitPattern, value.bitPattern)
        }
        XCTAssertEqual(LensDataNumber.precise(12), "12")
        XCTAssertEqual(LensDataNumber.precise(-1250), "-1250")
        XCTAssertEqual(LensDataNumber.precise(1e20), "1e20")
    }
}
