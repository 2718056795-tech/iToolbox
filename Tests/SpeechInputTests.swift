import Foundation
import XCTest
@testable import ToolboxCore

final class SpeechInputTests: XCTestCase {
    func testWhisperCuesRespectSilentEdgesAndOriginalChunkPosition() throws {
        let silence = [Float](repeating: 0, count: 16_000)
        let sound = [Float](repeating: 0.0002, count: 16_000)
        let pcm = silence + silence + silence + sound + silence + sound + silence
        try pcm.withUnsafeBufferPointer { samples in
            let first = try XCTUnwrap(SpeechInput.whisperWindow(samples, start: 0, end: 5))
            XCTAssertEqual(first.lowerBound, 2.88, accuracy: 0.0001)
            XCTAssertEqual(first.upperBound, 4.18, accuracy: 0.0001)
            let second = try XCTUnwrap(SpeechInput.whisperWindow(samples, start: 4, end: 8))
            XCTAssertEqual(second.lowerBound, 4.88, accuracy: 0.0001)
            XCTAssertEqual(second.upperBound, 6.18, accuracy: 0.0001)
            XCTAssertEqual(SpeechInput.whisperWindow(samples, start: 2.8, end: 4.3), 2.8..<4.3)
            XCTAssertNil(SpeechInput.whisperWindow(samples, start: 4, end: 5))
            XCTAssertNil(SpeechInput.whisperWindow(samples, start: -1, end: 4))
            XCTAssertNil(SpeechInput.whisperWindow(samples, start: 1, end: .infinity))
            XCTAssertNil(SpeechInput.whisperWindow(samples, start: .nan, end: 4))
            XCTAssertNil(SpeechInput.whisperWindow(samples, start: 9, end: 10))
        }
    }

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

    func testModernSpeechUsesEndRelativeToPartAndClipsAudioPadding() throws {
        let cue = try SpeechInput.cue("原文", start: 1.25, end: 1.75, duration: 3, audioOffset: 59)
        XCTAssertEqual(cue, NoteCue(start: 60.25, end: 60.75, text: "原文"))
        let padded = try SpeechInput.cue("原文", start: 2, end: 3.2, duration: 3, audioOffset: 59)
        XCTAssertEqual(padded?.end, 62)
        for end in [Double.nan, .infinity, 0.4, 1] {
            XCTAssertThrowsError(try SpeechInput.cue("正文", start: 1, end: end, duration: 4, audioOffset: 0))
        }
    }

    func testLegacySegmentsPreservePunctuationAndChunkOffset() throws {
        let text = "早安，🌊海岸。 Hello world! 再见。"
        func segment(_ word: String, _ timestamp: Double, _ duration: Double) -> SpeechInput.Segment {
            .init(timestamp: timestamp, duration: duration, substringRange: (text as NSString).range(of: word))
        }
        let words = [
            segment("早安", 1.5, 0.6), segment("海岸", 2.2, 0.5),
            segment("Hello", 4.5, 0.4), segment("world", 5.2, 6), segment("再见", 11.5, 0.5)
        ]
        let cues = try SpeechInput.cues(text, segments: words, duration: 13, audioOffset: 45)
        XCTAssertEqual(cues, [
            NoteCue(start: 46.5, end: 47.7, text: "早安，🌊海岸。"),
            NoteCue(start: 49.5, end: 56.2, text: "Hello world!"),
            NoteCue(start: 56.5, end: 57, text: "再见。")
        ])
    }

    func testZeroDurationSpeechEndsBeforeNextPhraseOrUnfinishedChunk() throws {
        let segments: [SpeechInput.Segment] = [1.0, 2.5, 44.9].enumerated().map { index, time in
            .init(timestamp: time, duration: 0, substringRange: NSRange(location: index, length: 1))
        }
        let cues = try SpeechInput.cues("甲乙丙", segments: segments, duration: 45, audioOffset: 45)
        XCTAssertEqual(cues, [
            NoteCue(start: 46, end: 47.5, text: "甲"),
            NoteCue(start: 47.5, end: 50.5, text: "乙"),
            NoteCue(start: 89.9, end: 90, text: "丙")
        ])
    }

    func testLegacySilenceIsDifferentFromMissingOrInvalidTiming() throws {
        XCTAssertEqual(try SpeechInput.cues(" \n", segments: [], duration: 10, audioOffset: 45), [])
        func word(_ time: Double, _ index: Int, length: Int = 1, duration: Double = 0.5) -> SpeechInput.Segment {
            .init(timestamp: time, duration: duration, substringRange: NSRange(location: index, length: length))
        }
        let invalid: [[SpeechInput.Segment]] = [
            [], [word(-1, 0)], [word(.nan, 0)], [word(10, 0)], [word(.infinity, 0)],
            [word(.nan, 0), word(2, 3)], [word(2, 0), word(1, 3)],
            [word(0, 0, duration: -1)], [word(0, 0, duration: .nan)],
            [word(0, 3), word(1, 0)], [word(0, 0), word(1, 0)],
            [word(0, 1)], [word(0, 2)], [word(0, NSNotFound)], [word(0, 3, length: Int.max)]
        ]
        for (index, segments) in invalid.enumerated() {
            XCTAssertThrowsError(try SpeechInput.cues("甲🌊乙", segments: segments, duration: 10, audioOffset: 45),
                                 "无效片段 \(index)") {
                XCTAssertTrue($0 is SpeechInput.InvalidTime)
            }
        }
        XCTAssertEqual(try SpeechInput.cues("甲🌊乙", segments: [word(1, 1, length: 2)], duration: 10,
                                            audioOffset: 0), [NoteCue(start: 1, end: 1.5, text: "甲🌊乙")])
        XCTAssertThrowsError(try SpeechInput.cues("Cafe\u{301}", segments: [word(1, 0, length: 4)],
                                                 duration: 10, audioOffset: 0))
    }
}
