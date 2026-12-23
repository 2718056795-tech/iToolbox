import Foundation
import XCTest
@testable import ToolboxCore

final class SpeechInputTests: XCTestCase {
    func testNeverSubstitutesMandarinAndCantonese() {
        let mandarin = Locale(identifier: "zh-CN")
        let cantonese = Locale(identifier: "zh-HK")
        for match in ["zh-CN", "zh-Hans-CN"] {
            XCTAssertTrue(SpeechInput.accepts(Locale(identifier: match), for: mandarin))
            XCTAssertFalse(SpeechInput.accepts(Locale(identifier: match), for: cantonese))
        }
        for match in ["zh-HK", "zh-Hant-HK", "yue-HK"] {
            XCTAssertTrue(SpeechInput.accepts(Locale(identifier: match), for: cantonese))
            XCTAssertFalse(SpeechInput.accepts(Locale(identifier: match), for: mandarin))
        }
        let english = Locale(identifier: "en-US")
        XCTAssertTrue(SpeechInput.accepts(Locale(identifier: "en-GB"), for: english))
        XCTAssertFalse(SpeechInput.accepts(Locale(identifier: "ja-JP"), for: english))
    }

    func testSpeechUsesOriginalAudioTrackOffset() throws {
        let cue = try XCTUnwrap(SpeechInput.cue("  海岸步道\n", start: 2.5, duration: 90, audioOffset: 72))
        XCTAssertEqual(cue.start, 74.5)
        XCTAssertEqual(cue.text, "海岸步道")
        let text = try TimelineNotes.markdown([cue], title: "实录", source: nil)
        XCTAssertTrue(text.contains("**01:14** 海岸步道"))
        XCTAssertNil(try SpeechInput.cue(" \n", start: 1, duration: 3, audioOffset: 0))
    }

    func testInvalidTimeDoesNotFabricateSubtitle() {
        for invalid in [-1.0, 4, .infinity, .nan] {
            XCTAssertThrowsError(try SpeechInput.cue("正文", start: invalid, duration: 4, audioOffset: 0))
        }
        XCTAssertThrowsError(try SpeechInput.cue("正文", start: 0, duration: 4, audioOffset: -1))
        XCTAssertThrowsError(try SpeechInput.cue("正文", start: 1, duration: .infinity, audioOffset: 0))
    }
}
