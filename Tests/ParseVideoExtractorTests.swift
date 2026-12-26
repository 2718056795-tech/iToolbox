import Foundation
import XCTest
@testable import ToolboxCore

/// Exercise the public resolver entry point. All URLs, API bodies and tags are synthetic.
final class ParseVideoExtractorTests: XCTestCase {
    private func page(_ value: String) -> MediaResponse { .page(Data(value.utf8)) }

    func testKuaiShouFollowsRedirectAndUsesOnlyUnmarkedPlayback() async throws {
        let html = #"""
        <script>window.INIT_STATE = {"feed":{"cards":[{}]},"share":{"result":1,"photo":{
          "caption":"test }\"",
          "coverUrls":[{"url":"https://p.yximgs.com/preview.jpg"}],
          "mainMvUrls":[{"url":"https://mv.kwimgs.com/watermark/clip.mp4"},
            {"url":"https://mv.kwimgs.com/movie.mp4?a=x%2By"},{"url":"//alt.kwimgs.com/m.mp4"}],
          "downloadUrl":"https://mv.kwimgs.com/share.mp4"
        }}};</script>
        """#
        let r = try await MediaResolver.resolve("分享 https://v.kuaishou.com/Example") { url, _, _ in
            if url.host == "v.kuaishou.com" {
                return .redirect(URL(string: "https://www.kuaishou.com/fw/long-video/100?share=abc%2B")!)
            }
            XCTAssertEqual(url.absoluteString, "https://www.kuaishou.com/fw/photo/100?share=abc%2B")
            return self.page(html)
        }
        XCTAssertEqual(r.count, 1)
        XCTAssertEqual(r.first?.kind, .video)
        XCTAssertEqual(r.first?.url.absoluteString, "https://mv.kwimgs.com/movie.mp4?a=x%2By")
        XCTAssertEqual(r.first?.previewURL?.lastPathComponent, "preview.jpg")
        XCTAssertEqual(r.first?.alternatives.map(\.host), ["alt.kwimgs.com"])
        XCTAssertEqual(r.first?.referer?.absoluteString, "https://www.kuaishou.com/")
    }

    func testKuaiShouAlbumIsOrderedAndNotBackgroundClip() async throws {
        let html = #"""
        window.INIT_STATE={"post":{"result":1,"photo":{
            "ext_params":{"atlas":{"cdn":["a.yximgs.com","a.yximgs.com.invalid","b.kwimgs.com"],
                "list":["a/b.jpg","a/c.webp","a/b.jpg","../fake.png"]}},
            "mainMvUrls":[{"url":"https://mv.kwimgs.com/clip.mp4"}]}}}
        """#
        let r = try await MediaResolver.resolve("https://www.kuaishou.com/short-video/sample") { _, _, _ in self.page(html) }
        XCTAssertEqual(r.map(\.kind), [.image, .image])
        XCTAssertEqual(r.map(\.url.lastPathComponent), ["b.jpg", "c.webp"])
        XCTAssertEqual(r.first?.alternatives.map(\.host), ["b.kwimgs.com"])
    }

    func testBadOrAmbiguousAlbumNeverFallsBackToSocialImage() async throws {
        let post = #"{"result":1,"photo":{"mainMvUrls":[{"url":"https://mv.kwimgs.com/clip.mp4"}]}}"#
        for state in [
            #"{"p":{"result":0,"photo":{"coverUrls":[{"url":"https://p.yximgs.com/p.jpg"}]}}}"#,
            #"{"p":{"result":1,"photo":{"mainMvUrls":[{"url":"https://evil.invalid/photo.mp4"}]}}}"#,
            #"{"p":{"result":1,"photo":{"ext_params":{"atlas":{"list":[]}},"mainMvUrls":[{"url":"https://mv.kwimgs.com/background.mp4"}]}}}"#,
            #"{"p":{"result":1,"photo":{"ext_params":{"atlas":{"cdn":["a.yximgs.com@invalid.example"],"list":["a.png"]}}}}}"#,
            "{\"one\":\(post),\"two\":\(post)}"
        ] {
            let html = #"<meta property="og:image" content="https://p.yximgs.com/logo.jpg">"# + "window.INIT_STATE=" + state
            await unavailable("https://www.kuaishou.com/short-video/test", name: "快手", payload: html)
        }
    }

    func testHaokanKeepsLargeStringIDOnlyAndRejectsMismatch() async throws {
        let src = "https://haokan.baidu.com/v?from=other&vid=99999999999999999999"
        let body = #"""
        {"errno":0,"data":{"apiData":{"curVideoMeta":{"id":"99999999999999999999",
          "playurl":"https://vd.bdstatic.com/clip.mp4?sig=opaque%2F","poster":"https://f.baidu.com/a.jpg"}}}}
        """#
        let r = try await MediaResolver.resolve(src) { url, _, _ in
            XCTAssertEqual(url.absoluteString, "https://haokan.baidu.com/v?_format=json&vid=99999999999999999999")
            return self.page(body)
        }
        XCTAssertEqual(r.first?.url.query, "sig=opaque%2F")
        XCTAssertEqual(r.first?.kind, .video)
        XCTAssertEqual(r.first?.previewURL?.host, "f.baidu.com")
        for changed in [body.replacingOccurrences(of: "999999", with: "123456"),
                        body.replacingOccurrences(of: "vd.bdstatic.com", with: "vd.bdstatic.com.invalid"),
                        body.replacingOccurrences(of: #""errno":0"#, with: #""errno":30020"#)] {
            await unavailable(src, name: "好看视频", payload: changed)
        }
        for url in ["https://haokan.baidu.com/v?vid=a", "https://haokan.baidu.com/v?vid=1&vid=2",
                    "https://haokan.baidu.com.evil.net/v?vid=1", "https://user@haokan.baidu.com/v?vid=1"] {
            XCTAssertNil(ParseVideoExtractor.request(for: try XCTUnwrap(URL(string: url))))
        }
    }

    private let cctvPage = "https://tv.cctv.com/2000/01/01/VIDEexample.shtml"
    private let cctvHTML = #"<script>var guid = "00000000000000000000000000000001";</script>"#
    private let cctvReply = #"""
    {"status":"001","is_invalid_copyright":0,"image":"https://p.cctvpic.com/preview.jpg",
     "hls_url":"https://hls.cntv.cdn20.com/show/main.m3u8","manifest":{"url":"https://example.org/unavailable"}}
    """#

    func testCCTVOnlyRequestsThePublicPlaylistForMatchingGUID() async throws {
        let r = try await MediaResolver.resolve(cctvPage) { url, ref, _ in
            if url.host == "tv.cctv.com" { return self.page(self.cctvHTML) }
            XCTAssertEqual(url.absoluteString, "https://vdn.apps.cntv.cn/api/getHttpVideoInfo.do?pid=00000000000000000000000000000001")
            XCTAssertEqual(ref?.absoluteString, "https://tv.cctv.com/")
            return self.page(self.cctvReply)
        }
        XCTAssertEqual(r.map(\.kind), [.hls])
        XCTAssertEqual(r.first?.previewURL?.lastPathComponent, "preview.jpg")
        XCTAssertEqual(r.first?.url.lastPathComponent, "main.m3u8")
        XCTAssertTrue(r.first?.alternatives.isEmpty == true)
        let item = try XCTUnwrap(r.first)
        do {
            _ = try await MediaResolver.download(item, to: FileManager.default.temporaryDirectory, index: 1) { url, _, _ in
                XCTAssertEqual(url, item.url, "Protected streams must not trigger any segment or key request")
                return self.page("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"key\"\n#EXTINF:2,\nv.ts\n#EXT-X-ENDLIST")
            }
            XCTFail("Protected playlist accepted")
        } catch HLSPlaylist.Issue.protectedContent {}
    }

    func testCCTVRejectsInvalidOrRestrictedResponse() async {
        for changed in [cctvReply.replacingOccurrences(of: "001", with: "400"),
                        cctvReply.replacingOccurrences(of: "copyright\":0", with: "copyright\":1"),
                        cctvReply.replacingOccurrences(of: "hls_url", with: "manifest_url"),
                        cctvReply.replacingOccurrences(of: "hls.cntv.cdn20.com", with: "cntv.cn.evil.net")] {
            do {
                _ = try await MediaResolver.resolve(cctvPage) { url, _, _ in
                    self.page(url.host == "tv.cctv.com" ? self.cctvHTML : changed)
                }
                XCTFail("Missing, restricted or invalid response accepted")
            } catch LinkError.noMedia(let name) { XCTAssertEqual(name, "央视网") }
            catch { XCTFail("Unexpected \(error)") }
        }
        await unavailable(cctvPage, name: "央视网", payload: #"var guid="bad";"#)
    }

    func testCCTVNewsLookupAcceptsOnlyBoundedSameHostRedirects() async throws {
        let response = try await MediaResolver.resolve(cctvPage) { url, _, _ in
            if url.host == "tv.cctv.com" { return self.page(self.cctvHTML) }
            if url.path == "/playback" { return self.page(self.cctvReply) }
            return .redirect(URL(string: "https://vdn.apps.cntv.cn/playback")!)
        }
        XCTAssertEqual(response.first?.kind, .hls)
        for redirect in ["https://other.example.org/playback", "https://vdn.apps.cntv.cn/loop"] {
            var count = 0
            do {
                _ = try await MediaResolver.resolve(cctvPage) { url, _, _ in
                    if url.host == "tv.cctv.com" { return self.page(self.cctvHTML) }
                    XCTAssertEqual(url.host, "vdn.apps.cntv.cn")
                    count += 1
                    return .redirect(URL(string: redirect)!)
                }
                XCTFail("Unexpected redirect accepted")
            } catch LinkError.redirect { XCTAssertLessThanOrEqual(count, 2) }
        }
    }

    func testPinShortLinkRewritesAfterEachRedirect() async throws {
        let r = try await MediaResolver.resolve("https://pin.it/test?tracking=ignored") { url, _, _ in
            switch url.host {
            case "pin.it":
                XCTAssertNil(url.query)
                return .redirect(URL(string: "https://api.pinterest.com/url_shortener/test")!)
            case "api.pinterest.com":
                return .redirect(URL(string: "https://www.pinterest.com/pin/1001/sent/?from=a")!)
            default:
                XCTAssertTrue(url.path.hasPrefix("/resource/PinResource/get"))
                return self.page(#"{"resource_response":{"status":"success","data":{"id":"1001","images":{"orig":{"url":"https://i.pinimg.com/originals/file.jpg"}}}}}"#)
            }
        }
        XCTAssertEqual(r.map(\.url.lastPathComponent), ["file.jpg"])
        XCTAssertEqual(r.first?.referer?.absoluteString, "https://www.pinterest.com/")
    }

    func testPublicAPIRoutingAndFileOnlyPlayback() async throws {
        let r = try await MediaResolver.resolve("https://streamable.com/e/example?tracking=ignored") { url, _, _ in
            XCTAssertEqual(url.absoluteString, "https://ajax.streamable.com/videos/example")
            return self.page(#"{"status":2,"files":{"webm":{"url":"https://cdn.streamable.com/media.webm"}}}"#)
        }
        XCTAssertEqual(r.map(\.kind), [.video])
        XCTAssertTrue(try XCTUnwrap(r.first).fileOnly)
        XCTAssertFalse(try XCTUnwrap(r.first).canTranscribe)
        let body = #"<video><source src="/data/test.mkv"></video>"#
        let videos = try await MediaResolver.resolve("https://files.example.org/index") { _, _, _ in self.page(body) }
        XCTAssertTrue(try XCTUnwrap(videos.first).fileOnly)
        let actualMP4 = try await MediaResolver.resolve("https://files.example.org/incorrect.mkv") { _, _, _ in
            .media(.init(kind: .video, ext: "mp4"))
        }
        XCTAssertTrue(try XCTUnwrap(actualMP4.first).canTranscribe)
    }

    func testUnsupportedOrLoginPagesNeverExportAnIconAsAnOriginal() async {
        for domain in ["www.pinterest.com","bsky.app","x.com","www.bilibili.com","weibo.com"] {
            do {
                _ = try await MediaResolver.resolve("https://\(domain)/login") { _, _, _ in
                    self.page(#"<meta property="og:image" content="https://images.example.org/login.jpg">"#)
                }
                XCTFail("Saved an unrelated poster from \(domain)")
            } catch LinkError.noMedia {}
            catch { XCTFail("Unexpected \(error)") }
        }
    }

    func testBlockedPostsDoNotChangeIntoImagesAcrossRedirects() async throws {
        for page in ["https://pin.it/Example", "https://main.bsky.dev/profile/test.example/post/3123456789023",
                     "https://streamable.com/example", "https://v.kuaishou.com/abc", "https://v.gifshow.com/abc",
                     "https://xhslink.com/post"] {
            for direct in [true, false] {
                do {
                    _ = try await MediaResolver.resolve(page) { url, _, _ in
                        if url.host == "verify.example.net" {
                            if direct { return .media(.init(kind: .image, ext: "jpg")) }
                            return self.page(#"<meta property="og:image" content="https://img.example.net/banner.jpg">"#)
                        }
                        return .redirect(URL(string:"https://verify.example.net/login")!)
                    }
                    XCTFail("Blocked page produced a download")
                } catch LinkError.noMedia {}
            }
        }
        let direct = try await MediaResolver.resolve("https://cdn.bsky.app/photo.jpg") { _, _, _ in
            .media(.init(kind: .image, ext: "jpg"))
        }
        XCTAssertEqual(direct.first?.kind, .image)
    }

    func testKnownPostCannotChangeIntoAnotherProvidersPost() async throws {
        var requests = [String]()
        do {
            _ = try await MediaResolver.resolve("https://pin.it/Example") { url, _, _ in
                requests.append(try XCTUnwrap(url.host))
                if url.host == "pin.it" {
                    return .redirect(URL(string: "https://streamable.com/unrelated42")!)
                }
                return self.page(#"{"status":2,"shortcode":"unrelated42","files":{"mp4":{"url":"https://cdn.streamable.com/unrelated.mp4"}}}"#)
            }
            XCTFail("A Pinterest link returned a Streamable post")
        } catch LinkError.noMedia {
            XCTAssertEqual(requests, ["pin.it"])
        }
    }

    func testOfficialVideoCDNRedirectsRemainUsable() async throws {
        for (source, destination) in [
            ("https://v.kuaishou.com/test", "https://cdn.kwimgs.com/clip.mp4"),
            ("https://v.gifshow.com/test", "https://cdn.kwimgs.com/clip.mp4"),
            ("https://x.com/example/status/12345", "https://video.twimg.com/clip.mp4")
        ] {
            let finalURL = try XCTUnwrap(URL(string: destination))
            let links = try await MediaResolver.resolve(source) { request, _, _ in
                request == finalURL ? .media(.init(kind: .video, ext: "mp4")) : .redirect(finalURL)
            }
            XCTAssertEqual(links.map(\.url), [finalURL])
        }
    }

    func testXPhotoRedirectUsesOriginalAndRejectsAnAvatar() async throws {
        let post = "https://x.com/example/status/12345"
        let photo = try XCTUnwrap(URL(string: "https://pbs.twimg.com/media/test?format=jpg&name=small"))
        let links = try await MediaResolver.resolve(post) { request, _, _ in
            request == photo ? .media(.init(kind: .image, ext: "jpg")) : .redirect(photo)
        }
        XCTAssertEqual(links.first?.url.absoluteString, "https://pbs.twimg.com/media/test?format=jpg&name=orig")

        let avatar = try XCTUnwrap(URL(string: "https://pbs.twimg.com/profile_images/test.jpg"))
        do {
            _ = try await MediaResolver.resolve(post) { request, _, _ in
                request == avatar ? .media(.init(kind: .image, ext: "jpg")) : .redirect(avatar)
            }
            XCTFail("An X avatar was offered as post media")
        } catch LinkError.noMedia {}
    }

    func testDirectUnsupportedM3U8StopsAtResolution() async {
        for tag in ["#EXT-X-KEY:METHOD=AES-128,URI=\"key\"\n", "#EXT-X-BYTERANGE:100@0\n", ""] {
            var count = 0
            do {
                _ = try await MediaResolver.resolve("https://cdn.example.org/vod.m3u8") { _, _, _ in
                    count += 1
                    return self.page("#EXTM3U\n\(tag)#EXTINF:3,\npart.ts\n")
                }
                XCTFail("Unsupported playlist presented a Save action")
            } catch let issue as HLSPlaylist.Issue {
                XCTAssertEqual(issue, tag.isEmpty ? .live : tag.contains("KEY") ? .protectedContent : .byteRange)
            } catch { XCTFail("Unexpected \(error)") }
            XCTAssertEqual(count, 1)
        }
    }

    private func unavailable(_ address: String, name: String, payload: String) async {
        do {
            _ = try await MediaResolver.resolve(address) { _, _, _ in self.page(payload) }
            XCTFail("Unavailable source should be rejected")
        } catch LinkError.noMedia(let actual) { XCTAssertEqual(actual, name) }
        catch { XCTFail("Unexpected \(error)") }
    }
}
