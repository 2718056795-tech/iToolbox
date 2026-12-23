import Foundation
import XCTest
@testable import ToolboxCore

final class VideoGIFTests: XCTestCase {
    func testArbitraryStartAndTrimAtVideoEnd() throws {
        let plan = try VideoGIF(videoDuration: 3601.75, start: 3599.75, duration: 12, fps: 6)
        XCTAssertEqual(plan.start, 3599.75)
        XCTAssertEqual(plan.duration, 2)
        XCTAssertEqual(plan.fps, 6)
        XCTAssertEqual(plan.frameCount, 12)
        XCTAssertEqual(plan.maxEdge, 720)
        XCTAssertEqual(plan.frames.first?.time, plan.start)
        XCTAssertEqual(try XCTUnwrap(plan.frames.last).time, 3601.75 - 1.0 / 6, accuracy: 1e-9)
        XCTAssertEqual(plan.frames.map(\.ticks).reduce(0, +), 200)
        XCTAssertEqual(Set(plan.frames.map(\.ticks)), [16, 17])
    }

    func testMaximumSpanAndFrameBudget() throws {
        XCTAssertEqual(VideoGIF.frameRates, [6, 10, 15])
        XCTAssertEqual(VideoGIF.maximumDuration, 12)
        for fps in VideoGIF.frameRates {
            let plan = try VideoGIF(videoDuration: 200, start: 88.1, duration: 12, fps: fps)
            XCTAssertEqual(plan.frameCount, 12 * fps)
            XCTAssertLessThanOrEqual(plan.maxEdge, 720)
            XCTAssertLessThanOrEqual(plan.maxEdge * plan.maxEdge * plan.frameCount, 16_000_000)
            XCTAssertEqual(plan.frames.map(\.ticks).reduce(0, +), 1_200)
            if fps == 15 { XCTAssertEqual(Set(plan.frames.map(\.ticks)), [6, 7]) }
            if fps == 10 { XCTAssertEqual(Set(plan.frames.map(\.ticks)), [10]) }
        }
    }

    func testFractionalTimingsNeverDriftOrSamplePastEnd() throws {
        for fps in VideoGIF.frameRates {
            for duration in [0.04, 0.077, 0.24, 0.499, 1.001, 3.742, 6.895, 11.999] {
                let plan = try VideoGIF(videoDuration: 19, start: 0.375, duration: duration, fps: fps)
                var elapsed = 0.0
                for frame in plan.frames {
                    XCTAssertGreaterThanOrEqual(frame.time, plan.start)
                    XCTAssertLessThan(frame.time, plan.start + duration)
                    XCTAssertEqual(frame.time - plan.start, elapsed, accuracy: 0.005001)
                    XCTAssertGreaterThanOrEqual(frame.ticks, 2)
                    XCTAssertLessThanOrEqual(frame.ticks, 65_535)
                    elapsed += frame.delay
                }
                XCTAssertEqual(elapsed, duration, accuracy: 0.005001)
            }
        }
    }

    func testPreviewKeepsTheLastSampleInsideTheTrack() throws {
        XCTAssertEqual(try VideoGIF.previewTime(0, videoDuration: 2), 0)
        XCTAssertEqual(try VideoGIF.previewTime(1.25, videoDuration: 2), 1.25)
        let last = try VideoGIF.previewTime(2, videoDuration: 2)
        XCTAssertLessThan(last, 2)
        XCTAssertGreaterThan(last, 1.999)
        XCTAssertEqual(last, try VideoGIF.previewTime(2.001, videoDuration: 2))
        XCTAssertEqual(try VideoGIF.previewTime(1, videoDuration: 1e-6), 0)
        XCTAssertThrowsError(try VideoGIF.previewTime(.nan, videoDuration: 1))
        XCTAssertThrowsError(try VideoGIF.previewTime(0, videoDuration: .infinity))
    }

    func testInvalidAndEmptyClipsAreRejected() throws {
        for bad in [0, -1, Double.nan, .infinity, -.infinity, .greatestFiniteMagnitude] {
            XCTAssertThrowsError(try VideoGIF(videoDuration: bad, start: 0, duration: 1, fps: 6))
            XCTAssertThrowsError(try VideoGIF(videoDuration: 1, start: 0, duration: bad, fps: 6))
            if bad != 0 { XCTAssertThrowsError(try VideoGIF(videoDuration: 1, start: bad, duration: 1, fps: 6)) }
        }
        for fps in [0, -10, 5, 12, 60, Int.max] {
            XCTAssertThrowsError(try VideoGIF(videoDuration: 2, start: 0, duration: 2, fps: fps))
        }
        XCTAssertThrowsError(try VideoGIF(videoDuration: 2, start: 2, duration: 1, fps: 6))
        XCTAssertThrowsError(try VideoGIF(videoDuration: 2, start: 1.99, duration: 1, fps: 10))
        XCTAssertThrowsError(try VideoGIF(videoDuration: 36, start: 0, duration: 12.1, fps: 10))
        XCTAssertEqual(try VideoGIF(videoDuration: 6, start: 5.96, duration: 3, fps: 15).frameCount, 2)
    }

    func testLegacyFullLengthTimingIsUnchanged() throws {
        XCTAssertEqual(try VideoGIF.fullLength(0.02).frameCount, 1)
        XCTAssertEqual(try VideoGIF.fullLength(2).frameCount, 20)
        let plan = try VideoGIF.fullLength(29.35)
        XCTAssertEqual(plan.frameCount, 80)
        XCTAssertEqual(plan.frames.map(\.ticks).reduce(0, +), 2935)
        XCTAssertEqual(try VideoGIF.fullLength(80 * 655.35).frames.map(\.ticks).max(), 65_535)
        XCTAssertThrowsError(try VideoGIF.fullLength(80 * 655.35 + 1))
        XCTAssertThrowsError(try VideoGIF.fullLength(.nan))
    }
}
