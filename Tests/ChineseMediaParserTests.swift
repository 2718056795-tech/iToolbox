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
          {"aweme_id":"123","video":{"play_addr":{"url_list":["file:///wrong","https://aweme.snssdk.com/aweme/v1/playwm/?key=a%2Fb+c"]}}}
        ]}}}};</script>
        """#
        let media = ChineseMediaParser.parse(html, pageURL: douyin)
        XCTAssertEqual(media.map(\.url.absoluteString), ["https://aweme.snssdk.com/aweme/v1/play/?key=a%2Fb+c"])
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

    func testRedUsesImageKeyAndKeepsOnlyLightPreviewForSelection() throws {
        let json = #"""
        {"noteData":{"data":{"noteData":{"imageList":[{
          "fileId":"spectrum/photo_id",
          "url":"http://sns-web-i10.rednotecdn.com/200001010000/share/spectrum/photo_id!rnh5jpg",
          "infoList":[{"imageScene":"H5_PRV","url":"http://sns-web-i10.rednotecdn.com/200001010000/share/spectrum/photo_id?imageView2/2/w/240"}]
        }]}}}}
        """#
        let item = try XCTUnwrap(ChineseMediaParser.parse(json, pageURL: red).first)
        XCTAssertEqual(item.url.absoluteString, "https://sns-img-bd.xhscdn.com/spectrum/photo_id")
        XCTAssertEqual(item.alternatives.map(\.host), ["sns-img-qc.xhscdn.com","ci.xiaohongshu.com"])
        XCTAssertEqual(item.previewURL?.query, "imageView2/2/w/240")
        XCTAssertTrue(([item.url] + item.alternatives).allSatisfy { url in
            !url.absoluteString.contains("rnh5jpg") && url != item.previewURL
        })
    }

    func testRedRecoversNestedImageKeyAndAvoidsPreviewsAndUnsafePaths() throws {
        let source = try XCTUnwrap(URL(string: "https://sns-webpic-qc.xhscdn.com/200001010100/token/notes_pre_post/spectrum/pic!nd_dft_wlteh_jpg"))
        let sources = ChineseMediaParser.originalLinks(for: source, kind: .image)
        XCTAssertEqual(sources.first?.path, "/notes_pre_post/spectrum/pic")
        XCTAssertFalse(sources.contains(source))
        XCTAssertTrue(ChineseMediaParser.isWatermarked(source))
        let bad = #"{"noteData":{"note":{"imageList":[{"fileId":"../illegal"},{"fileId":"//intruder.example.org/a"},{"urlPre":"https://cdn.example.com/thumbnail.jpg"}]}}}"#
        XCTAssertTrue(ChineseMediaParser.parse(bad, pageURL: red).isEmpty)
    }

    func testRedPrefersVideoSourceKeyAndSeparatesCover() throws {
        let json = #"""
        {"noteData":{"note":{"type":"video",
          "imageList":[{"urlPre":"https://cdn.example.org/cover.jpg"}],
          "video":{"consumer":{"originVideoKey":"stream/original.mp4"},"media":{"stream":{
            "h264":[{"masterUrl":"https://sns-video-hw.xhscdn.com/web.mp4"}]
          }}}
        }}}
        """#
        let item = try XCTUnwrap(ChineseMediaParser.parse(json, pageURL: red).first)
        XCTAssertEqual(item.kind, .video)
        XCTAssertEqual(item.url.absoluteString, "https://sns-video-bd.xhscdn.com/stream/original.mp4")
        XCTAssertEqual(item.previewURL?.lastPathComponent, "cover.jpg")
        XCTAssertTrue(item.alternatives.contains { $0.lastPathComponent == "web.mp4" })
        XCTAssertFalse(item.alternatives.contains { $0.lastPathComponent == "cover.jpg" })
    }

    func testDouyinNeverChoosesMarkedDownloadEvenWhenNoOtherSourceExists() throws {
        let json = #"""
        {"aweme_detail":{"video":{
          "cover":{"url_list":["https://p9-sign.douyinpic.com/cover.jpg"]},
          "play_addr":{"url_list":["https://media.douyinvod.com/main.mp4?wm=1","https://media.douyinvod.com/stream.mp4"]},
          "download_addr":{"url_list":["https://media.douyinvod.com/export.mp4"]}
        }}}
        """#
        let item = try XCTUnwrap(ChineseMediaParser.parse(json, pageURL: douyin).first)
        XCTAssertEqual(item.previewURL?.lastPathComponent, "cover.jpg")
        XCTAssertEqual(item.url.lastPathComponent, "stream.mp4")
        XCTAssertTrue(item.alternatives.isEmpty)
        let onlyDownload = #"{"aweme_detail":{"video":{"download_addr":{"url_list":["https://cdn.example.com/export.mp4"]}}}}"#
        XCTAssertTrue(ChineseMediaParser.parse(onlyDownload, pageURL: douyin).isEmpty)
    }

    func testDouyinPhotoDoesNotUseWatermarkedRenditionOrAlbumVideo() throws {
        let json = #"""
        {"aweme_detail":{"images":[
          {"url_list":["https://p9-sign.douyinpic.com/a~tplv-dy-lqen-new:1280:q80.webp","https://p9-sign.douyinpic.com/a~tplv-dy-lqen-new:1280:q80.jpeg?x-signature=a%2Fb+c"],
           "download_url_list":["https://p9-sign.douyinpic.com/a~tplv-dy-lqen-new-water:1280:q80.jpeg"]},
          {"url_list":["https://p9-sign.douyinpic.com/b~tplv-dy-lqen-new-water:1280:q80.jpeg"]}
        ],"video":{"play_addr":{"url_list":["https://example.org/slideshow.mp4"]}}}}
        """#
        let items = ChineseMediaParser.parse(json, pageURL: douyin)
        XCTAssertEqual(items.count, 1)
        let item = try XCTUnwrap(items.first)
        XCTAssertEqual(item.kind, .image)
        XCTAssertEqual(item.url.pathExtension, "jpeg")
        XCTAssertEqual(item.url.query, "x-signature=a%2Fb+c")
        XCTAssertEqual(item.alternatives.map(\.pathExtension), ["webp"])
    }

    func testWatermarkFilterOnlyActsOnRecognizedPlatformURLs() throws {
        let userFile = try XCTUnwrap(URL(string: "https://host.example.org/watermark.jpg"))
        XCTAssertEqual(ChineseMediaParser.originalLinks(for: userFile, kind: .image), [userFile])
        let marked = try XCTUnwrap(URL(string: "https://media.douyinvod.com/file.mp4?watermark=1"))
        XCTAssertTrue(ChineseMediaParser.originalLinks(for: marked, kind: .video).isEmpty)
        let clean = try XCTUnwrap(URL(string: "https://media.douyinvod.com/file.mp4?watermark=0"))
        XCTAssertEqual(ChineseMediaParser.originalLinks(for: clean, kind: .video), [clean])
    }
}
