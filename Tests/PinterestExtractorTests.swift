import Foundation
import XCTest
@testable import ToolboxCore

final class PinterestExtractorTests: XCTestCase {
    func testPinRequestsUseAnonymousResourceAndDropSharingParameters() throws {
        let open = try XCTUnwrap(URL(string: "https://www.pinterest.com/pin/a-title--1001/sent/?tracking=ignored"))
        let request = try XCTUnwrap(PinterestExtractor.request(for: open))
        let url = try XCTUnwrap(URLComponents(url: request, resolvingAgainstBaseURL: false))
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "www.pinterest.com")
        XCTAssertEqual(url.path, "/resource/PinResource/get/")
        XCTAssertEqual(url.queryItems?.map(\.name), ["data"])
        let data = try XCTUnwrap(url.queryItems?.first?.value?.data(using: .utf8))
        let arguments = try JSONSerialization.jsonObject(with: data) as? [String: [String: String]]
        XCTAssertEqual(arguments?["options"], ["id": "1001", "field_set_key": "unauth_react_main_pin"])
    }

    func testShortLinkUsesOfficialRedirectAndRejectsOtherPaths() throws {
        let short = try XCTUnwrap(URL(string: "http://pin.it/AbC12?tracking=ignored"))
        XCTAssertEqual(PinterestExtractor.request(for: short)?.absoluteString, "https://pin.it/AbC12")
        for address in [
            "https://pin.it/AbC12/extra",
            "https://pinterest.com/user/board/",
            "https://pinterest.com/pin/not-a-number/",
            "https://pinterest.com/pin/1001/related/",
            "https://pinterest.com.example/pin/1001/",
            "https://user@www.pinterest.com/pin/1001/"
        ] {
            XCTAssertNil(PinterestExtractor.request(for: try XCTUnwrap(URL(string: address))), address)
        }
    }

    func testShortLinkToCountrySiteKeepsTheCanonicalPinRequest() async throws {
        var hosts = [String]()
        let links = try await MediaResolver.resolve("https://pin.it/Example") { request, _, _ in
            hosts.append(try XCTUnwrap(request.host))
            if request.host == "pin.it" {
                return .redirect(URL(string: "https://www.pinterest.co.uk/pin/example--1001/sent/?from=ab")!)
            }
            XCTAssertTrue(request.path.hasPrefix("/resource/PinResource/get"))
            let body = #"{"resource_response":{"status":"success","data":{"id":"1001","images":{"orig":{"url":"https://i.pinimg.com/originals/sample.jpg"}}}}}"#
            return .page(Data(body.utf8))
        }
        XCTAssertEqual(hosts, ["pin.it", "www.pinterest.com"])
        XCTAssertEqual(links.first?.url.path, "/originals/sample.jpg")
    }

    func testOriginalImageAndResizedPreviewAreSeparate() throws {
        let links = try parse("""
            "images": {
                "orig": {"url": "https://i.pinimg.com/originals/sample.jpg"},
                "474x": {"url": "https://i.pinimg.com/474x/sample.jpg"}
            }
            """)
        let image = try XCTUnwrap(links.first)
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(image.kind, .image)
        XCTAssertEqual(image.url.absoluteString, "https://i.pinimg.com/originals/sample.jpg")
        XCTAssertEqual(image.previewURL?.absoluteString, "https://i.pinimg.com/474x/sample.jpg")
        XCTAssertEqual(image.referer?.absoluteString, "https://www.pinterest.com/pin/1001/")
    }

    func testVideoPrefersHighestVerifiedKindAndKeepsOnlyDistinctCDNFallbacks() throws {
        let links = try parse("""
            "videos": {"video_list": {
                "V_LARGE": {"url": "https://v1.pinimg.com/videos/max.mp4", "width": 1080, "height": 1920},
                "V_DUPLICATE": {"url": "https://v1.pinimg.com/videos/max.mp4", "width": 1080},
                "V_SMALL": {"url": "https://v1.pinimg.com/videos/small.mp4", "width": 360},
                "V_HLS": {"url": "https://v1.pinimg.com/videos/stream.m3u8", "width": 1920},
                "V_OTHER": {"url": "https://v1.pinimg.com.example/videos/foreign.mp4", "width": 3000}
            }},
            "images": {"orig": {"url": "https://i.pinimg.com/originals/cover.jpg"}}
            """)
        let video = try XCTUnwrap(links.first)
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(video.kind, .video)
        XCTAssertEqual(video.url.absoluteString, "https://v1.pinimg.com/videos/max.mp4")
        XCTAssertEqual(video.alternatives.map(\.absoluteString), ["https://v1.pinimg.com/videos/small.mp4"])
        XCTAssertEqual(video.previewURL?.absoluteString, "https://i.pinimg.com/originals/cover.jpg")
    }

    func testStoryUsesPublicVideoList() throws {
        let links = try parse("""
            "story_pin_data": {"pages": [{"blocks": [
                {"type": "story_pin_paragraph_block", "text": "Example"},
                {"type": "story_pin_video_block", "video": {"video_list": {
                    "V_TEST": {"url": "https://v1.pinimg.com/videos/story.mp4", "width": 720}
                }}}
            ]}]}
            """)
        XCTAssertEqual(links.map(\.kind), [.video])
        XCTAssertEqual(links.first?.url.lastPathComponent, "story.mp4")
    }

    func testUnknownEndpointReturnsNilAndKnownEndpointRejectsUnavailablePin() throws {
        let foreign = try XCTUnwrap(URL(string: "https://pinterest.com/pin/1001/"))
        XCTAssertNil(try PinterestExtractor.parse(Data("not JSON".utf8), responseURL: foreign))
        let api = try XCTUnwrap(PinterestExtractor.request(for: foreign))
        assertUnavailable { _ = try PinterestExtractor.parse(Data("not JSON".utf8), responseURL: api) }
        assertUnavailable { _ = try self.parse("""
            "images": {"orig": {"url": "https://i.pinimg.com/originals/sample.jpg"}}
            """, responseID: "2001") }
        assertUnavailable { _ = try self.parse("""
            "images": {"474x": {"url": "https://i.pinimg.com/474x/sample.jpg"}}
            """) }
        assertUnavailable { _ = try self.parse("""
            "images": {"orig": {"url": "https://i.pinimg.com.example/originals/sample.jpg"}}
            """) }
        assertUnavailable { _ = try self.parse("""
            "embed": {"src": "https://example.org/video"},
            "images": {"orig": {"url": "https://i.pinimg.com/originals/cover.jpg"}}
            """) }
        assertUnavailable { _ = try self.parse("""
            "is_video": true, "videos": null,
            "images": {"orig": {"url": "https://i.pinimg.com/originals/cover.jpg"}}
            """) }
    }

    private func parse(_ properties: String, responseID: String = "1001") throws -> [MediaLink] {
        let source = try XCTUnwrap(URL(string: "https://www.pinterest.com/pin/1001/"))
        let response = try XCTUnwrap(PinterestExtractor.request(for: source))
        let json = "{\"resource_response\":{\"status\":\"success\",\"data\":{\"id\":\"\(responseID)\",\(properties)}}}"
        let links = try PinterestExtractor.parse(Data(json.utf8), responseURL: response)
        return try XCTUnwrap(links)
    }

    private func assertUnavailable(_ test: () throws -> Void, line: UInt = #line) {
        XCTAssertThrowsError(try test(), line: line) { error in
            guard case LinkError.noMedia("Pinterest") = error else {
                return XCTFail("Unexpected error: \(error)", line: line)
            }
        }
    }
}
