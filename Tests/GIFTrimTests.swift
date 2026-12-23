import XCTest
@testable import ToolboxCore

final class GIFTrimTests: XCTestCase {
    func testHandleRestoresLengthAfterPassingThroughEndOfMovie() throws {
        var trim = try GIFTrim(seconds: 91.25)
        XCTAssertEqual(try trim.plan().frameCount, 50)
        trim.resize(14)
        XCTAssertEqual(trim.length, 12)
        trim.moveStart(90)
        XCTAssertEqual(trim.length, 1.25)
        trim.moveStart(99)
        XCTAssertEqual(trim.length, 0.1, accuracy: 1e-9)
        XCTAssertEqual(try trim.plan().frameCount, 2)
        XCTAssertEqual(trim.end, trim.total)
        trim.moveStart(-1)
        XCTAssertEqual(trim.start, 0)
        XCTAssertEqual(trim.length, 12)
        trim.moveStart(73.26)
        trim.resize(1.25)
        XCTAssertTrue(trim.previewEnd)
        trim.moveStart(90.5)
        XCTAssertFalse(trim.previewEnd)
        trim.moveStart(15)
        XCTAssertEqual(trim.length, 1.25)
    }

    func testFourSecondVideoAndStepControls() throws {
        var trim = try GIFTrim(seconds: 4)
        trim.setRate(6)
        trim.moveStart(trim.start + 0.1)
        trim.resize(trim.length - 0.1)
        let plan = try trim.plan()
        XCTAssertEqual(plan.frameCount, 23)
        XCTAssertEqual(plan.start, 0.1)
        XCTAssertEqual(plan.duration, 3.8, accuracy: 1e-9)
        XCTAssertEqual(plan.frames.reduce(0) { $0 + $1.ticks }, 380)
        trim.setRate(15)
        XCTAssertEqual(try trim.plan().frameCount, 57)
        trim.setRate(120)
        XCTAssertEqual(trim.fps, 15)
    }

    func testShortClipBoundariesAreSafe() throws {
        for bad in [Double.nan, .infinity, -.infinity, -1, 0, 0.039] {
            XCTAssertThrowsError(try GIFTrim(seconds: bad))
        }
        for length in [0.04, 0.05, 0.09, 0.1] {
            var trim = try GIFTrim(seconds: length)
            trim.moveStart(1)
            trim.resize(0)
            XCTAssertEqual(trim.start, 0)
            XCTAssertEqual(trim.length, length)
            XCTAssertEqual(try trim.plan().frameCount, 2)
        }
        var trim = try GIFTrim(seconds: 15)
        trim.resize(-1)
        trim.moveStart(.nan)
        trim.resize(.infinity)
        XCTAssertEqual(trim.length, 0.1)
        XCTAssertEqual(trim.start, 0)
    }

    func testSeekBySecondOrTimecode() {
        for (text, value) in [("1:23.5", 83.5), ("  83.5  ", 83.5), ("01：23,50", 83.5),
                              ("2:00:04.12", 7204.12), ("0:00", 0), ("65:01.70", 3901.7)] {
            XCTAssertEqual(GIFTrim.parse(text), value)
            XCTAssertEqual(GIFTrim.parse(GIFTrim.timestamp(value)), value)
        }
        XCTAssertEqual(GIFTrim.timestamp(59.999), "01:00.00")
        XCTAssertEqual(GIFTrim.timestamp(3_599.999), "1:00:00.00")
        XCTAssertEqual(GIFTrim.timestamp(.nan), "—")
        for broken in ["", ":", "1:", ":3", "00:60", "1:60:00", "3.2:11", "1:0:0:0",
                       "00:0.2.0", "-1", "1e6", "nan", "1 2", "9.", String(repeating: "9", count: 512)] {
            XCTAssertNil(GIFTrim.parse(broken))
        }
    }
}
