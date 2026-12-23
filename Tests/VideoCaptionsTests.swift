import XCTest
@testable import ToolboxCore

final class VideoCaptionsTests: XCTestCase {
    private let sample = URL(string: "https://www.bilibili.com/video/BV0000000000?p=2&tracking=remove")!
    private let meta = #"{"data":{"title":"标题","pages":[{"cid":11},{"cid":22,"part":"下篇"}]}}"#
    func testPartAndPreferredLanguageWithPublicSubtitles() async throws {
        let result = try await VideoCaptions.read(URL(string: "https://b23.tv/test")!, language: "zh-CN") { url, _, dest in
            XCTAssertNil(dest)
            switch url.path {
            case "/test": return .redirect(self.sample)
            case "/x/web-interface/view":
                XCTAssertEqual(url.query, "bvid=BV0000000000")
                return .page(Data(self.meta.utf8))
            case "/x/player/v2":
                XCTAssertEqual(url.query, "bvid=BV0000000000&cid=22")
                return .page(Data(#"{"data":{"subtitle":{"subtitles":[{"lan":"en","subtitle_url":"//i.hdslb.com/en"},{"lan":"ai-zh","subtitle_url":"//i.hdslb.com/zh"}]}}}"#.utf8))
            case "/zh": return .page(Data(#"{"body":[{"from":0,"to":4.325,"content":"你好"},{"from":5.2,"content":"下篇"}]}"#.utf8))
            default: throw VideoCaptions.Failure.unavailable
            }
        }
        XCTAssertEqual(result.source.query, "p=2")
        XCTAssertEqual(result.title, "标题 · 下篇")
        XCTAssertEqual(result.cues.map(\.text), ["你好","下篇"])
        XCTAssertEqual(result.cues.last?.start, 5.2)
        XCTAssertEqual(result.cues.first?.end, 4.325)
        XCTAssertNil(result.cues.last?.end)
        let note = try TimelineNotes.markdown(result.cues, title: result.title, source: result.source)
        XCTAssertTrue(note.contains("下篇"))
        XCTAssertFalse(note.contains("tracking"))
    }

    func testNoPrivateLookupWhenMissingOrForeignCaption() async throws {
        for url in ["", "https://elsewhere.example.org/test"] {
            var calls = 0
            do {
                _ = try await VideoCaptions.read(sample, language: "zh") { address, _, _ in
                    calls += 1
                    XCTAssertEqual(address.host, "api.bilibili.com")
                    if calls == 1 { return .page(Data(self.meta.utf8)) }
                    return .page(Data(#"{"data":{"subtitle":{"subtitles":[{"subtitle_url":"\#(url)"}]}}}"#.utf8))
                }
                XCTFail("不能把缺失或非平台字幕当作成功")
            } catch {}
            XCTAssertEqual(calls, 2)
        }
    }

    func testInvalidTimingCannotBePublishedAsAnEstimatedCue() async {
        for pair in ["1,0.1", "1,1", "false,4", "1,true", "1,864001"] {
            let values = pair.split(separator: ",")
            do {
                _ = try await VideoCaptions.read(sample, language: "zh") { url, _, _ in
                    switch url.path {
                    case "/x/web-interface/view": return .page(Data(self.meta.utf8))
                    case "/x/player/v2":
                        return .page(Data(#"{"data":{"subtitle":{"subtitles":[{"lan":"zh","subtitle_url":"//i.hdslb.com/zh"}]}}}"#.utf8))
                    case "/zh":
                        return .page(Data(#"{"body":[{"from":\#(values[0]),"to":\#(values[1]),"content":"正文"}]}"#.utf8))
                    default: throw VideoCaptions.Failure.unavailable
                    }
                }
                XCTFail("错误时间不应生成字幕")
            } catch VideoCaptions.Failure.timing {
                continue
            } catch {
                XCTFail("错误类型不符")
            }
        }
    }
}
