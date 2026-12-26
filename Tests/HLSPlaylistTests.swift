import XCTest
@testable import ToolboxCore

final class HLSPlaylistTests: XCTestCase {
    private let base = URL(string: "https://cdn.example.com/video/list.m3u8?session=one")!
    private let segment = "#EXTINF:6.5,\npart.ts\n"
    private let end = "#EXT-X-ENDLIST"

    private func parse(_ lines: String) throws -> HLSPlaylist {
        try HLSPlaylist.parse(Data(("#EXTM3U\n" + lines).utf8), pageURL: base)
    }

    private func reject(_ source: String, _ expected: HLSPlaylist.Issue,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(source), file: file, line: line) {
            XCTAssertEqual($0 as? HLSPlaylist.Issue, expected, file: file, line: line)
        }
    }

    func testMasterSelectsBestMuxedVideoAndPreservesQuery() throws {
        let list = #"""
        #EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=3840x2160,CODECS="hvc1.1.6.L93.B0,mp4a.40.2",AUDIO="other"
        external-audio.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1920x1080,CODECS="avc1.640028"
        silent.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=3000000,CODECS="mp4a.40.2,avc1.640028",RESOLUTION=1920x1080
        ../high/list.m3u8?token=a%2Fb+c
        #EXT-X-STREAM-INF:BANDWIDTH=2000000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1920x1080
        lower-bitrate.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=3600000,CODECS="avc1.64001f,mp4a.40.2",RESOLUTION=1280x720
        lower-resolution.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=7000000,CODECS="mp4a.40.2"
        audio.m3u8
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="other",NAME="English, stereo",URI="audio.m3u8"
        """#
        XCTAssertEqual(try parse(list), .master(URL(string: "https://cdn.example.com/high/list.m3u8?token=a%2Fb+c")!))
    }

    func testInBandAudioAndMissingCodecLists() throws {
        let external = #"""
        #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",URI="sound.m3u8"
        #EXT-X-STREAM-INF:BANDWIDTH=900000,AUDIO="a"
        movie.m3u8
        """#
        reject(external, .separateAudio)
        reject(external + "\n#EXT-X-STREAM-INF:BANDWIDTH=10,CODECS=\"avc1.64001f\"\nsilent.m3u8", .separateAudio)
        let both = external + "\n" + #"#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="Original""#
        XCTAssertEqual(try parse(both), .master(URL(string: "https://cdn.example.com/video/movie.m3u8")!))
        let simple = "#EXT-X-STREAM-INF:BANDWIDTH=8\nlow\n#EXT-X-STREAM-INF:BANDWIDTH=12\nhigh"
        XCTAssertEqual(try parse(simple), .master(URL(string: "https://cdn.example.com/video/high")!))
    }

    func testVODPreservesOrderAndRepeatedSegments() throws {
        let text = "\u{feff}#EXTM3U\r\n#EXT-X-KEY:METHOD=NONE\r\n" + segment
            + "#EXTINF:2.2,Title\r\n//elsewhere.example.org/part.ts\r\n" + segment + end
        let list = try HLSPlaylist.parse(Data(text.utf8), pageURL: base)
        let first = URL(string: "https://cdn.example.com/video/part.ts")!
        let second = URL(string: "https://elsewhere.example.org/part.ts")!
        XCTAssertEqual(list, .media(initialization: nil, segments: [first, second, first], duration: 15.2))
        reject(String(repeating: "#EXTINF:1e308,\nvideo.ts\n", count: 2) + end, .invalid)
    }

    func testFragmentedMP4MapWithCommaAndEqualsSigns() throws {
        let list = #"""
        #EXT-X-MAP:URI="/init.mp4?x=1,2&y=b="
        #EXTINF:2,
        clip1.m4s
        #EXT-X-MAP:URI="/init.mp4?x=1,2&y=b="
        #EXTINF:1,
        clip2.m4s
        #EXT-X-ENDLIST
        """#
        let map = URL(string: "https://cdn.example.com/init.mp4?x=1,2&y=b=")!
        let segments = ["clip1.m4s", "clip2.m4s"].map { URL(string: "https://cdn.example.com/video/" + $0)! }
        XCTAssertEqual(try parse(list), .media(initialization: map, segments: segments, duration: 3))
        reject("#EXTINF:1,\nclip1.m4s\n" + end, .missingMap)
        reject(segment + "#EXT-X-MAP:URI=\"new.mp4\"\n" + end, .discontinuous)
    }

    func testRefusesEncryptionEvenWhenItChangesMidstream() {
        for tag in [
            "#EXT-X-KEY:METHOD=AES-128,URI=\"key\"",
            "#EXT-X-KEY:METHOD=SAMPLE-AES,KEYFORMAT=\"com.apple.streamingkeydelivery\"",
            "#EXT-X-KEY:METHOD=NONE,URI=\"key\"",
            "#EXT-X-KEY:METHOD=NONE,METHOD=SAMPLE-AES",
            "#EXT-X-KEY:URI=\"missing-method\"",
            "#EXT-X-SESSION-KEY:METHOD=AES-128,URI=\"key\""
        ] {
            reject(segment + tag + "\n" + segment + end, .protectedContent)
        }
    }

    func testRejectsLiveRangesAndNonContiguousMedia() {
        reject("#EXT-X-PLAYLIST-TYPE:VOD\n" + segment, .live)
        reject("#EXT-X-BYTERANGE:100@0\n" + segment + end, .byteRange)
        reject("#EXT-X-MAP:URI=\"init.mp4\",BYTERANGE=\"128@0\"\n" + segment + end, .byteRange)
        for tag in ["#EXT-X-GAP", "#EXT-X-DISCONTINUITY", "#EXT-X-SKIP:SKIPPED-SEGMENTS=2"] {
            reject(segment + tag + "\n" + segment + end, .discontinuous)
        }
    }

    func testEveryFetchedURLUsesPublicURLPolicy() {
        for uri in ["http://[::1]/a", "file:///private/a", "http://192.168.1.1/a", "https://user:pw@cdn.example.com/a",
                    "https://cdn.example.com/" + String(repeating: "a", count: 16_384)] {
            XCTAssertThrowsError(try parse("#EXT-X-STREAM-INF:BANDWIDTH=1\n" + uri))
            XCTAssertThrowsError(try parse("#EXT-X-MAP:URI=\"\(uri)\"\n" + segment + end))
            XCTAssertThrowsError(try parse("#EXTINF:1,\n" + uri + "\n" + end))
        }
    }

    func testRejectsBrokenOrMixedPlaylists() {
        XCTAssertThrowsError(try HLSPlaylist.parse(Data("<html>".utf8), pageURL: base))
        for text in ["#EXTINF:1,\n" + end, end, "part.ts\n" + end, "#EXT-X-STREAM-INF:BANDWIDTH=1",
                     segment + "#EXT-X-STREAM-INF:BANDWIDTH=2\nvideo.m3u8", "#EXTINF:NaN,\npart.ts\n" + end] {
            reject(text, .invalid)
        }
    }

    func testMaximumSegmentCount() throws {
        let maximum = String(repeating: segment, count: 3000)
        guard case .media(_, let segments, let duration) = try parse(maximum + end) else { return XCTFail("Expected media") }
        XCTAssertEqual(segments.count, 3000)
        XCTAssertEqual(duration, 19_500)
        reject(maximum + segment + end, .tooMany)
    }
}
