import XCTest
@testable import ToolboxCore

final class WebMediaParserTests: XCTestCase {
    private let page = URL(string: "https://example.org/posts/one")!

    func testCardsResolveRelativePathsAndEntitiesInDocumentOrder() {
        let html = """
        <BASE href="/assets/">
        <META data-label='A > B' CONTENT = 'first.jpg?a=1&amp;b=2&#38;c=3' PROPERTY='og:image:secure_url' />
        <meta name="twitter:image:src" content="first.jpg?a=1&#x26;b=2&c=3">
        <meta property=og:image:url content=//cdn.example.org/next.png>
        <img src="logo.png">
        """
        let links = WebMediaParser.parse(html, pageURL: page)
        XCTAssertEqual(links.map { $0.url.absoluteString }, [
            "https://example.org/assets/first.jpg?a=1&b=2&c=3",
            "https://cdn.example.org/next.png"
        ])
        XCTAssertTrue(links.allSatisfy { $0.kind == .image && $0.referer == page })
    }

    func testVideoSourcesWithDuplicateCardAndUnrelatedMarkup() {
        let html = """
        <!-- <video src="comment.mp4"> -->
        <script>const stale = '<video src="stale.mp4">'</script>
        <meta property="og:image" content="cover.png">
        <video controls poster="poster.png">
            <SOURCE src='clip.mp4' type='video/mp4'>
            <source src='playlist.m3u8'>
        </video>
        <audio><source src='audio.m4a'></audio>
        <video src='../second.mov'></video>
        <meta property='og:video:url' content='/posts/clip.mp4'>
        <meta name='twitter:player:stream' content='//cdn.example.org/file?key=1&amp;expires=2'>
        """
        let links = WebMediaParser.parse(html, pageURL: page)
        XCTAssertEqual(links.map { $0.url.absoluteString }, [
            "https://example.org/posts/clip.mp4",
            "https://example.org/second.mov",
            "https://cdn.example.org/file?key=1&expires=2"
        ])
        XCTAssertTrue(links.allSatisfy { $0.kind == .video && $0.referer == page })
    }

    func testLinkedDataDoesNotFollowEmbedsOrReadLogos() {
        let html = #"""
        <script type="application/ld+json">
        {"@graph":[{"@type":"WebPage","mainEntity":{
          "@type":["Thing","https://schema.org/VideoObject"],"contentUrl":"\/raw?id=1\u0026n=2",
          "embedUrl":"https://embed.example.org/watch","thumbnailUrl":"cover.jpg",
          "publisher":{"logo":{"@type":"ImageObject","contentUrl":"ad.jpg"}}
        }}]}
        </script>
        """#
        let links = WebMediaParser.parse(html, pageURL: page)
        XCTAssertEqual(links.map(\.kind), [.video])
        XCTAssertEqual(links.first?.url.absoluteString, "https://example.org/raw?id=1&n=2")
    }

    func testMultipleLinkedPhotosAndInvalidScripts() {
        let html = """
        <script type="application/ld+json">{invalid}</script>
        <script type="application/ld+json; charset=utf-8">
        [{"@type":"ImageObject","contentUrl":"/a.jpg"},{"contentUrl":"//cdn.example.org/b.png"}]
        </script>
        """
        let links = WebMediaParser.parse(html, pageURL: page)
        XCTAssertEqual(links.map(\.kind), [.image, .image])
        XCTAssertEqual(links.map { $0.url.lastPathComponent }, ["a.jpg", "b.png"])
    }

    func testNoFalseSuccessForPlayersManifestsAndUnsafeSources() {
        let html = """
        <meta name=twitter:image content='cover.jpg'>
        <meta name=twitter:player content='https://example.org/embed/1'>
        <meta property=og:video content='https://example.org/embed/2'>
        <video src='https://example.org/index.mpd'><source src='javascript:alert(1)'></video>
        <script type="application/ld+json">{"@type":"VideoObject","embedUrl":"https://example.org/player"}</script>
        <video src='file:///private/video.mov'></video><video src='https://localhost/private.mp4'></video>
        """
        XCTAssertTrue(WebMediaParser.parse(html, pageURL: page).isEmpty)
        XCTAssertTrue(WebMediaParser.parse("<meta property=og:image content='", pageURL: page).isEmpty)
    }
}
