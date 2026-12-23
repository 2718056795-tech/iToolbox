import XCTest
@testable import ToolboxCore

final class ChineseMediaParserTests: XCTestCase {
    private let red = URL(string: "https://xhslink.com/o/share")!
    private let douyin = URL(string: "https://www.iesdouyin.com/share/video/123/")!

    func testRedMobileAlbumHandlesJavaScriptOnlyValuesWithoutChangingURLs() {
        let html = #"""
        <script>window.__INITIAL_STATE__ = {
          "placeholder": undefined, "state":new Map([]), "extra":new Set([]), "title":"a < b } \"quoted\"",
          "noteData":{"data":{"noteData":{"imageList":[
            {"urlDefault":"http:\u002F\u002Fcdn.example.com/undefined?a=1\u0026b=2","url":"https://cdn.example.com/preview"},
            {"infoList":[{"imageScene":"WB_DFT","url":"//cdn.example.com/2.jpg"},{"url":"//cdn.example.com/tiny"}]},
            {"url":"https://cdn.example.com/2.jpg"}
          ]}}}
        }; window.other = {};</script>
        """#
        let media = ChineseMediaParser.parse(html, pageURL: red)
        XCTAssertEqual(media.map(\.url.absoluteString), ["https://cdn.example.com/undefined?a=1&b=2", "https://cdn.example.com/2.jpg"])
        XCTAssertTrue(media.allSatisfy { $0.referer == red && $0.kind == .image })
    }

    func testRedDesktopSelectsCurrentVideoAndSkipsCoverAndRecommendations() {
        let page = URL(string: "https://www.xiaohongshu.com/explore/1234567890abcdef12345678")!
        let html = #"""
        <script>window.__INITIAL_STATE__={"note":{"noteDetailMap":{
          "other":{"note":{"imageList":[{"url":"https://cdn.example.com/other"}]}},
          "1234567890abcdef12345678":{"note":{
            "type":"video","imageList":[{"url":"https://cdn.example.com/cover"}],
            "video":{"media":{"stream":{"h264":[
              {"videoBitrate":100,"masterUrl":"https://cdn.example.com/low.mp4"},
              {"videoBitrate":500,"masterUrl":"https://cdn.example.com/high.mp4"},
              {"videoBitrate":600,"masterUrl":"https://cdn.example.com/index.m3u8"}
            ]}}}
          }}
        }}}</script>
        """#
        let media = ChineseMediaParser.parse(html, pageURL: page)
        XCTAssertEqual(media.map(\.url.lastPathComponent), ["high.mp4"])
        XCTAssertEqual(media.first?.kind, .video)
        XCTAssertTrue(ChineseMediaParser.parse(html, pageURL: page.deletingLastPathComponent()
            .appendingPathComponent("000000000000000000000000")).isEmpty)
    }

    func testDouyinShareChoosesMatchingItemAndLeavesSignedQueryAlone() {
        let html = #"""
        <script>window._ROUTER_DATA = {"loaderData":{"video_(id)/page":{"videoInfoRes":{"item_list":[
          {"aweme_id":"999","images":[{"url_list":["https://cdn.example.com/other"]}]},
          {"aweme_id":"123","video":{"play_addr":{"url_list":["file:///wrong","https://cdn.example.com/playwm/?key=a%2Fb+c"]}}}
        ]}}}};</script>
        """#
        let media = ChineseMediaParser.parse(html, pageURL: douyin)
        XCTAssertEqual(media.map(\.url.absoluteString), ["https://cdn.example.com/playwm/?key=a%2Fb+c"])
        XCTAssertEqual(media.first?.kind, .video)
    }

    func testDouyinShortLinkAlbumAndMotionClip() {
        let page = URL(string: "https://v.douyin.com/example/")!
        let html = #"""
        <script>window._ROUTER_DATA={"loaderData":{"slides_(id)/page":{"videoInfoRes":{"item_list":[
          {"images":[{"url_list":["//cdn.example.com/1.jpg","//cdn.example.com/1-backup.jpg"],
          "video":{"play_addr":{"url_list":["//cdn.example.com/1.mov"]}}},
          {"display_image":{"url_list":["//cdn.example.com/2.jpg"]}}],
          "video":{"play_addr":{"url_list":["//cdn.example.com/slideshow.mp4"]}}}
        ]}}}}</script>
        """#
        let media = ChineseMediaParser.parse(html, pageURL: page)
        XCTAssertEqual(media.map(\.url.lastPathComponent), ["1.jpg", "1.mov", "2.jpg"])
        XCTAssertEqual(media.map(\.kind), [.image, .video, .image])
    }

    func testDouyinEncodedStateAndBestPlayableVariant() throws {
        let json = #"""
        {"app":{"videoDetail":{"detail":{"awemeId":123,"video":{"bitRate":[
          {"bitRate":200,"playAddr":{"urlList":["https://cdn.example.com/hd.mp4"]}},
          {"bitRate":100,"playAddr":{"urlList":["https://cdn.example.com/sd.mp4"]}}
        ]}}}}}
        """#
        let encoded = try XCTUnwrap(json.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        let html = "<script type='application/json' id='RENDER_DATA'>\(encoded)</script>"
        let media = ChineseMediaParser.parse(html, pageURL: douyin)
        XCTAssertEqual(media.map(\.url.lastPathComponent), ["hd.mp4"])
    }

    func testMissingInvalidAndBlockedPagesReturnNoMedia() {
        let forbidden = #"{"noteData":{"note":{"type":"video","imageList":[{"url":"https://cdn.example.com/cover"}]}}}"#
        XCTAssertTrue(ChineseMediaParser.parse(forbidden, pageURL: red).isEmpty)
        let broken = #"<script>window._ROUTER_DATA={"hello":"unterminated"</script>"#
        XCTAssertTrue(ChineseMediaParser.parse(broken, pageURL: douyin).isEmpty)
        let unknown = URL(string: "https://notdouyin.com/share/video/123")!
        let json = #"{"aweme_detail":{"video":{"play_addr":{"url_list":["//cdn.example.com/main.mp4"]}}}}"#
        XCTAssertTrue(ChineseMediaParser.parse(json, pageURL: unknown).isEmpty)
        XCTAssertEqual(ChineseMediaParser.parse(json, pageURL: douyin).count, 1)
    }
}
