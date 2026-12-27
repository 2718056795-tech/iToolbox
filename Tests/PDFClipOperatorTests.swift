import Foundation
import XCTest
@testable import ToolboxCore

final class PDFClipOperatorTests: XCTestCase {
    func testRawLimitAndZlibEnvelope() throws {
        let original = Data("q 0 0 500 50 re W n BT /F1 12 Tf (Figure) Tj ET Q".utf8)
        XCTAssertEqual(try PDFClipPayload.decode(original, flate: false), original)
        XCTAssertEqual(try PDFClipPayload.checksum(original), 400690172)
        XCTAssertNil(try PDFClipPayload.decode(Data(count: PDFClipPayload.limit + 1), flate: false))
        XCTAssertNil(try PDFClipPayload.decode(Data(), flate: true))
        let code = "eJwrVDAAQlMDEFYoSlUIV8hTcApR0HczVDA0UghJU9Bwy0wvLUrVVAjJUnANUQgEABfiC/w="
        let stream = try XCTUnwrap(Data(base64Encoded: code))
        #if canImport(Compression)
        XCTAssertEqual(try PDFClipPayload.decode(stream, flate: true), original)
        #endif
        var invalid = stream
        invalid[invalid.count - 1] ^= 1
        XCTAssertNil(try PDFClipPayload.decode(invalid, flate: true))
        invalid = stream
        invalid[0] = 0
        XCTAssertNil(try PDFClipPayload.decode(invalid, flate: true))
    }

    func testOnlyAnActualRectangularClipChanges() throws {
        let prefix = #"/W /re /n (re W n (x) \(re W n\)) Tj [(re W n) 10 <7265>] TJ /Tag << /W (re W n) >> BDC"#
        let suffix = " % re W n\nEMC"
        let content = prefix + "\nq 0 1 2 3 re W % comment\n n Q 4 3 2 1 re\nW\nn" + suffix
        let expected = prefix + "\nq 0 1 2 3 re   % comment\n n Q 4 3 2 1 re\n \nn" + suffix
        let result = try XCTUnwrap(PDFClipOperators.comparison(Data(content.utf8)))
        XCTAssertEqual(result, Data(expected.utf8))
        XCTAssertEqual(result.count, content.utf8.count)
    }

    func testUnrelatedOrUnparseableStreamsAreNeverComparisonCandidates() throws {
        let prefix = "0 0 80 40 re W n "
        for sample in ["(re W n) Tj", "re /W n", "0 0 m 12 12 l W n", "re W* n",
                       "0 0 10 10 re W f", "re W", "re W no", "BI /W 2 /H 1 ID re W n EI",
                       prefix + "(unterminated", prefix + "<FF", prefix + ">>", prefix + "[",
                       prefix + "BI /W 1 ID ABC EI", prefix + "q re W* n Q"] {
            XCTAssertNil(try PDFClipOperators.comparison(Data(sample.utf8)), sample)
        }
    }

    func testInkControlRetainsBothClipsAndTextAdvanceAndIgnoresLiterals() throws {
        let code = "0 0 12 60 re W n BT /BT 11 Tf 0 Tr (BT Tr) Tj [(BT)] TJ ET"
        let result = try XCTUnwrap(PDFClipOperators.variants(Data(code.utf8)))
        let expected = "0 0 12 60 re W n BT 3 Tr  /BT 11 Tf 0 Tr 3 Tr  (BT Tr) Tj [(BT)] TJ ET"
        XCTAssertEqual(result.withoutText, Data(expected.utf8))
        XCTAssertEqual(result.unclipped, Data(code.replacingOccurrences(of: " W ", with: "   ").utf8))
    }
}
