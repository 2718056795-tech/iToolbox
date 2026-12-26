import Foundation
import XCTest
@testable import ToolboxCore

final class CommonsExtractorTests: XCTestCase {
    func testPublicDesktopAndMobileFileLinksUseTheSameAnonymousRequest() throws {
        let title = "File:海邊圖+100%.JPG"
        let addresses = [
            "https://commons.wikimedia.org/wiki/File:海邊圖+100%.JPG?utm_source=discard",
            "https://commons.m.wikimedia.org/wiki/File%3A%E6%B5%B7%E9%82%8A%E5%9C%96%2B100%25.JPG#fragment",
            "https://commons.wikimedia.org/w/index.php?title=File%3A%E6%B5%B7%E9%82%8A%E5%9C%96%2B100%25.JPG&uselang=zh"
        ]
        let requests = try addresses.map { address in
            let page = try XCTUnwrap(URL(string: address))
            XCTAssertTrue(CommonsExtractor.isSite(page))
            return try XCTUnwrap(CommonsExtractor.request(for: page), address)
        }
        XCTAssertEqual(Set(requests).count, 1)
        let components = try XCTUnwrap(URLComponents(url: requests[0], resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "commons.wikimedia.org")
        XCTAssertEqual(components.path, "/w/api.php")
        XCTAssertEqual(
            components.queryItems,
            [
                URLQueryItem(name: "action", value: "query"),
                URLQueryItem(name: "format", value: "json"),
                URLQueryItem(name: "formatversion", value: "2"),
                URLQueryItem(name: "prop", value: "imageinfo"),
                URLQueryItem(name: "iiprop", value: "url|mime|size"),
                URLQueryItem(name: "iiurlwidth", value: "320"),
                URLQueryItem(name: "redirects", value: "1"),
                URLQueryItem(name: "titles", value: title)
            ]
        )
        XCTAssertTrue(requests[0].absoluteString.contains("%2B100%25.JPG"))
        let withSpace = try api("https://commons.wikimedia.org/w/index.php?title=File:Two+words.png")
        XCTAssertTrue(withSpace.absoluteString.hasSuffix("titles=File:Two_words.png"))
    }

    func testRejectsOtherHostsNonFilesAndAmbiguousTitles() throws {
        for address in [
            "https://commons.wikimedia.org.example/wiki/File:Sample.jpg",
            "https://other.wikimedia.org/wiki/File:Sample.jpg",
            "https://reader@commons.wikimedia.org/wiki/File:Sample.jpg",
            "https://commons.wikimedia.org:444/wiki/File:Sample.jpg",
            "https://commons.wikimedia.org/wiki/Category:Images",
            "https://commons.wikimedia.org/wiki/File:First.jpg%7CFile:Second.jpg",
            "https://commons.wikimedia.org/wiki/File:First.jpg?title=File:Second.jpg",
            "https://commons.wikimedia.org/wiki/File:Directory%2FSample.jpg",
            "https://commons.wikimedia.org/wiki/File:Sample.jpg?oldid=42",
            "https://commons.wikimedia.org/w/index.php?title=File:First.jpg&title=File:Second.jpg",
            "https://commons.wikimedia.org/wiki/File:" + String(repeating: "字", count: 85) + ".jpg"
        ] {
            XCTAssertNil(CommonsExtractor.request(for: try XCTUnwrap(URL(string: address))), address)
        }
        XCTAssertFalse(CommonsExtractor.isSite(try XCTUnwrap(URL(string:
            "https://commons.wikimedia.org.example/wiki/File:Sample.jpg"))))
    }

    func testOriginalFileAliasesUseTheSameAnonymousRequestAsTheFilePage() throws {
        let expected = try api("https://commons.wikimedia.org/wiki/File:漢字+照片.jpg")
        let encodedName = "%E6%BC%A2%E5%AD%97%2B%E7%85%A7%E7%89%87.jpg"
        for alias in [
            "https://commons.wikimedia.org/wiki/Special:FilePath/漢字+照片.jpg?utm_source=discard",
            "https://commons.m.wikimedia.org/wiki/Special:Redirect/file/" + encodedName,
            "https://commons.wikimedia.org/w/index.php?title=Special%3AFilePath%2F" + encodedName,
            "https://commons.wikimedia.org/w/index.php?title=Special%3ARedirect%2Ffile%2F" + encodedName
        ] {
            XCTAssertEqual(try api(alias), expected, alias)
        }
        XCTAssertTrue(expected.absoluteString.contains("%2B"))
    }

    func testFileAliasesRejectThumbnailsRevisionsAndAmbiguousPaths() throws {
        for path in [
            "/wiki/Special:FilePath/Example.jpg?width=320",
            "/wiki/Special:Redirect/file/Example.jpg?height=320",
            "/w/index.php?title=Special:Redirect/file/Example.jpg&width=320",
            "/wiki/Special:FilePath/Example.jpg?oldid=12",
            "/w/index.php?title=Special:FilePath/Example.jpg&timestamp=20260101000000",
            "/wiki/Special:Redirect/file/Folder/Example.jpg",
            "/wiki/Special:FilePath/Folder%2FExample.jpg",
            "/wiki/Special:FilePath/Example.jpg/",
            "/wiki/Special:FilePath/",
            "/wiki/Special:Redirect/page/12345",
            "/wiki/Special:Redirect/file/Example.jpg?url=https://example.org/Other.jpg",
            "/w/index.php?title=Special:FilePath/Example.jpg&title=File:Other.jpg"
        ] {
            let url = try XCTUnwrap(URL(string: "https://commons.wikimedia.org" + path))
            XCTAssertNil(CommonsExtractor.request(for: url), path)
        }
    }

    func testResolvesOriginalAndMatchingPreviewWithoutTrackingOrReferer() throws {
        let file = "海邊圖+100%.JPG"
        let title = "File:" + file
        let escaped = "%E6%B5%B7%E9%82%8A%E5%9C%96%2B100%25.JPG"
        let request = try api("https://commons.wikimedia.org/wiki/File:" + escaped)
        let original = cdn + "a/a9/" + escaped
        let preview = "https://thumb.wikimedia.org/wikipedia/commons/thumb/a/a9/\(escaped)/320px-\(escaped)"
        let result = try parse([page(title: title, images: [
            info(url: original + "?utm_content=original", preview: preview + "?utm_content=thumbnail")
        ])], request: request)
        let link = try XCTUnwrap(result.first)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(link.kind, .image)
        XCTAssertEqual(link.url.absoluteString, original)
        XCTAssertEqual(link.previewURL?.absoluteString, preview)
        XCTAssertNil(link.referer)
        XCTAssertTrue(link.alternatives.isEmpty)
    }

    func testFollowsVerifiedRedirectsAndAcceptsLongFileTitles() throws {
        let name = String(repeating: "字", count: 83) + ".webm"
        let title = "File:" + name
        let escaped = try XCTUnwrap(name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed))
        let original = cdn + "a/a9/" + escaped
        let preview = cdn + "thumb/a/a9/\(escaped)/320px-thumbnail.jpg"
        let request = try api("https://commons.wikimedia.org/wiki/file:example.webm")
        let result = try parse(
            [page(title: title, images: [info(url: original, mime: "video/webm", preview: preview)])],
            request: request,
            normalized: [["from": "file:example.webm", "to": "File:Example.webm"]],
            redirects: [
                ["from": "File:Example.webm", "to": "File:Interim.webm"],
                ["from": "File:Interim.webm", "to": title]
            ]
        )
        let link = try XCTUnwrap(result.first)
        XCTAssertEqual(link.kind, .video)
        XCTAssertTrue(link.fileOnly)
        XCTAssertEqual(link.url.absoluteString, original)
        XCTAssertEqual(link.previewURL?.absoluteString, preview)
        XCTAssertNotNil(CommonsExtractor.request(for: try XCTUnwrap(URL(string:
            "https://commons.wikimedia.org/wiki/" + title))))
    }

    func testUnscaledAndUnrelatedPreviewsCannotReplaceOriginal() throws {
        let original = cdn + "a/a9/Example.jpg"
        for preview in [
            original + "?utm_content=thumbnail_unscaled",
            cdn + "thumb/a/a9/Other.jpg/320px-Other.jpg",
            cdn + "thumb/a/a9/Example.jpg/320px-Other.jpg",
            "https://example.org/wikipedia/commons/thumb/a/a9/Example.jpg/320px-Example.jpg"
        ] {
            let result = try parse([page(images: [info(url: original, preview: preview)])])
            XCTAssertEqual(result.first?.url.absoluteString, original)
            XCTAssertNil(result.first?.previewURL)
            XCTAssertTrue(result.first?.alternatives.isEmpty == true)
        }
    }

    func testRejectsSubstitutionsMixedPagesAndMultipleRevisions() throws {
        let original = info()
        for pages in [
            [page(title: "File:ExAmple.jpg")],
            [page(), page(title: "File:Another.jpg")],
            [page(images: [original, original])],
            [page(images: [info(url: cdn + "a/a9/Another.jpg")])],
            [page(images: [info(url: cdn + "thumb/a/a9/Example.jpg/320px-Example.jpg")])],
            [page(images: [info(url: cdn + "archive/a/a9/20060101000000!Example.jpg")])],
            [page(images: [info(url: "https://thumb.wikimedia.org/wikipedia/commons/a/a9/Example.jpg")])],
            [page(images: [info(url: "https://upload.wikimedia.org.example/wikipedia/commons/a/a9/Example.jpg")])]
        ] {
            XCTAssertThrowsError(try parse(pages))
        }
        XCTAssertThrowsError(try parse([page(title: "File:Another.jpg")],
                                       normalized: [["from": "File:Example.jpg", "to": "File:Another.jpg"]]))
        XCTAssertThrowsError(try parse([page(title: "File:Another.jpg")],
                                       redirects: [["from": "File:Unknown.jpg", "to": "File:Another.jpg"]]))
        XCTAssertThrowsError(try parse([page()], redirects: [
            ["from": "File:Example.jpg", "to": "File:Another.jpg"],
            ["from": "File:Another.jpg", "to": "File:Example.jpg"]
        ]))
    }

    func testUnavailableRestrictedAndOversizedFilesReportErrors() throws {
        let request = try api()
        var missing = page()
        missing["missing"] = true
        XCTAssertThrowsError(try parse([missing])) { error in
            guard case LinkError.http(404) = error else { return XCTFail("Expected a missing file error") }
        }
        var hidden = info()
        hidden["filehidden"] = true
        XCTAssertThrowsError(try parse([page(images: [hidden])])) { error in
            guard case LinkError.http(403) = error else { return XCTFail("Expected a restricted file error") }
        }
        XCTAssertThrowsError(try CommonsExtractor.parse(Data(#"{"error":{"code":"readapidenied"}}"#.utf8),
                                                          responseURL: request)) { error in
            guard case LinkError.http(403) = error else { return XCTFail("Expected a restricted API error") }
        }
        XCTAssertThrowsError(try parse([page(images: [info(size: MediaFormat.maximumFileBytes + 1)])])) { error in
            guard case LinkError.tooLarge = error else { return XCTFail("Expected a file size error") }
        }
        XCTAssertEqual(try parse([page(images: [info(size: MediaFormat.maximumFileBytes)])]).count, 1)
    }

    func testUnsupportedMimeAndMismatchedExtensionsAreRejected() throws {
        for (name, mime) in [
            ("Example.svg", "image/svg+xml"), ("Example.ogv", "video/ogg"),
            ("Example.ogg", "audio/ogg"), ("Example.jpg", "video/mp4")
        ] {
            let title = "File:" + name
            let request = try api("https://commons.wikimedia.org/wiki/" + title)
            let images = [info(url: cdn + "a/a9/" + name, mime: mime)]
            XCTAssertThrowsError(try parse([page(title: title, images: images)], request: request)) { error in
                guard case LinkError.invalidFile = error else { return XCTFail("Expected an unsupported format error") }
            }
        }
    }

    func testPageAndOtherAPIResponsesAreIgnoredAndMalformedImageinfoThrows() throws {
        let unrelated = try XCTUnwrap(URL(string: "https://commons.wikimedia.org/w/api.php?action=query&prop=info"))
        XCTAssertNil(try CommonsExtractor.parse(Data(), responseURL: unrelated))
        let page = try XCTUnwrap(URL(string: "https://commons.wikimedia.org/wiki/File:Example.jpg"))
        XCTAssertNil(try CommonsExtractor.parse(Data(), responseURL: page))
        XCTAssertThrowsError(try CommonsExtractor.parse(Data("<html>Unavailable</html>".utf8), responseURL: api()))
        let multi = try XCTUnwrap(URL(string: api().absoluteString + "&titles=File:Other.jpg"))
        XCTAssertThrowsError(try CommonsExtractor.parse(Data(#"{"query":{"pages":[]}}"#.utf8), responseURL: multi))
    }

    private let cdn = "https://upload.wikimedia.org/wikipedia/commons/"

    private func api(_ page: String = "https://commons.wikimedia.org/wiki/File:Example.jpg") throws -> URL {
        try XCTUnwrap(CommonsExtractor.request(for: XCTUnwrap(URL(string: page))))
    }

    private func page(title: String = "File:Example.jpg", images: [[String: Any]]? = nil) -> [String: Any] {
        ["title": title, "ns": 6, "imagerepository": "local", "imageinfo": images ?? [info()]]
    }

    private func info(url: String? = nil, mime: String = "image/jpeg",
                      size: Int = 9_022, preview: String? = nil) -> [String: Any] {
        var image: [String: Any] = ["url": url ?? cdn + "a/a9/Example.jpg", "mime": mime, "size": size]
        image["thumburl"] = preview
        return image
    }

    private func parse(_ pages: [[String: Any]], request: URL? = nil, normalized: [[String: String]] = [],
                       redirects: [[String: String]] = []) throws -> [MediaLink] {
        let data = try JSONSerialization.data(withJSONObject: [
            "query": ["pages": pages, "normalized": normalized, "redirects": redirects]
        ])
        let result = try CommonsExtractor.parse(data, responseURL: request ?? api())
        return try XCTUnwrap(result)
    }
}
