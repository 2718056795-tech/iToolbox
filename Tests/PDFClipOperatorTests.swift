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

    func testUnclippedInkControlRequiresOptInAndPreservesTheOriginal() throws {
        for show in ["<0001> Tj", "(ABC) Tj", "[() 20 <0001> -30 (abc)] TJ", "(abc) '", "2 0 (abc) \""] {
            let code = "q 0 g 16 30 64 64 re f 1 g BT /F2 24 Tf 0 Tr 32 54 Td \(show) ET Q"
            let input = (Data([0, 1]) + Data(code.utf8)).dropFirst(2)
            XCTAssertNil(try PDFClipOperators.comparison(input))
            XCTAssertNil(try PDFClipOperators.variants(input))
            let pair = try XCTUnwrap(PDFClipOperators.variants(input, allowUnclippedText: true))
            XCTAssertEqual(pair.unclipped, input)
            let expected = "q 0 g 16 30 64 64 re f 1 g BT 3 Tr  /F2 24 Tf 0 Tr 3 Tr  32 54 Td \(show) ET Q"
            XCTAssertEqual(pair.withoutText, Data(expected.utf8))
            XCTAssertEqual(input, Data(code.utf8))
        }
    }

    func testInkOptInDoesNotAcceptEmptyPaintOrUnsupportedStreams() throws {
        let text = "BT (A) Tj ET"
        for sample in ["BT ET", "BT 0 Tr ET", "(A) Tj", "BT () Tj ET", "BT < > Tj ET", "BT <xx> Tj ET",
                       "BT [0 () <> -3] TJ ET", "BT [(A)] Tj ET", "BT (A) TJ ET", "BT (A) /Tj ET",
                       "BT /Tj /TJ ET", "BT << /Text (A) >> /Meta BDC EMC ET",
                       "BT (literal \\(A\\) Tj) ET", "BT % (A) Tj\n ET", "BT BT (A) Tj ET ET", "BT (A) Tj",
                       "BI /W 1 ID x EI " + text, "1 2 3 4 re W* n " + text, "1 2 3 4 re W f " + text,
                       "1 2 m 3 4 l W n " + text, text + " re W", text + " [", text + " <<", text + " ("] {
            XCTAssertNil(try PDFClipOperators.variants(Data(sample.utf8), allowUnclippedText: true), sample)
        }
        let tooMany = Data(String(repeating: "BT (a) Tj ET ", count: 32_001).utf8)
        XCTAssertNil(try PDFClipOperators.variants(tooMany, allowUnclippedText: true))
        var tooBig = Data(text.utf8)
        tooBig.append(Data(repeating: 32, count: PDFClipPayload.limit - tooBig.count))
        XCTAssertNil(try PDFClipOperators.variants(tooBig, allowUnclippedText: true))
        let clipped = Data(("1 2 3 4 re W n " + text).utf8)
        let usual = try XCTUnwrap(PDFClipOperators.variants(clipped))
        let explicit = try XCTUnwrap(PDFClipOperators.variants(clipped, allowUnclippedText: true))
        XCTAssertEqual(explicit.unclipped, usual.unclipped)
        XCTAssertEqual(explicit.withoutText, usual.withoutText)
    }

    func testSuppressGlyphOutlinesMatchesSameColorContoursOnly() throws {
        // Synthetic faux-bold CJK pattern: curved glyph contour stroked in the
        // same colour right on top of a text run, alongside a cell clip.
        let contour = "0 0 m 1 0 2 1 3 2 c 4 3 5 4 6 5 c 6 2 5 0 0 0 c h S"
        let stream = """
        q 0 0 320 180 re W n /Cs1 cs 0 0 0 sc
        q 1 0 0 1 0 0 cm BT 8.1 0 0 8.1 32 54 Tm /C1 1 Tf <03ef> Tj ET Q
        0.206 w /Cs2 CS 0 SC q 1 0 0 1 33 55 cm \(contour) Q Q
        """
        let data = Data(stream.utf8)
        let plain = try XCTUnwrap(PDFClipOperators.variants(data, allowUnclippedText: true))
        XCTAssertTrue(String(decoding: plain.withoutText, as: UTF8.self).contains("h S Q"))
        let suppressed = try XCTUnwrap(PDFClipOperators.variants(data, allowUnclippedText: true,
                                                                 suppressGlyphOutlines: true))
        XCTAssertEqual(suppressed.unclipped, plain.unclipped)
        let text = String(decoding: suppressed.withoutText, as: UTF8.self)
        XCTAssertTrue(text.contains("h n Q"))
        XCTAssertFalse(text.contains("h S Q"))

        // White contour over black text, straight-line rule, thick stroke (>0.5pt),
        // or distant vector art must never be suppressed.
        let rejected = [
            "0 g BT 8.1 0 0 8.1 32 54 Tm /F1 1 Tf (A) Tj ET 0.206 w 1 G q 1 0 0 1 33 55 cm \(contour) Q",
            "0 g BT 8.1 0 0 8.1 32 54 Tm /F1 1 Tf (A) Tj ET 0.206 w 0 G 32 54 m 44 54 l S",
            "0 g BT 8.1 0 0 8.1 32 54 Tm /F1 1 Tf (A) Tj ET 0.8 w 0 G q 1 0 0 1 33 55 cm \(contour) Q",
            "0 g BT 8.1 0 0 8.1 32 54 Tm /F1 1 Tf (A) Tj ET 0.206 w 0 G q 1 0 0 1 220 140 cm \(contour) Q"
        ]
        for sample in rejected {
            let result = try XCTUnwrap(PDFClipOperators.variants(Data(sample.utf8), allowUnclippedText: true,
                                                                 suppressGlyphOutlines: true))
            let output = String(decoding: result.withoutText, as: UTF8.self)
            XCTAssertTrue(output.contains(" S"), sample)
        }
    }

    func testNonTextComplexClipInsideBalancedFrameIsPreserved() throws {
        let iconMask = "q 10 10 m 30 10 l 34 10 34 30 30 30 c 10 30 l h W* n 0.5 g 10 10 24 20 re f Q"
        let curvedMask = "q 10 10 m 30 10 l 34 10 34 30 30 30 c 10 30 l h W n 0.5 g 10 10 24 20 re f Q"
        let body = " q 0 0 320 180 re W n BT /F1 12 Tf 40 60 Td (OK) Tj ET Q"
        for mask in [iconMask, curvedMask] {
            let pair = try XCTUnwrap(PDFClipOperators.variants(Data((mask + body).utf8), allowUnclippedText: true))
            let unclipped = String(decoding: pair.unclipped, as: UTF8.self)
            let withoutText = String(decoding: pair.withoutText, as: UTF8.self)
            XCTAssertTrue(unclipped.contains("h W"), mask)
            XCTAssertTrue(withoutText.contains("h W"), mask)
            XCTAssertTrue(withoutText.contains("BT 3 Tr "), mask)
        }
        // Any text inside a complex clip frame or a non-n complex clip must fail closed.
        for bad in [
            "q 10 10 m 30 10 l 34 10 34 30 30 30 c h W* n BT /F1 12 Tf 12 14 Td (NO) Tj ET Q",
            "q 10 10 m 30 10 l 34 10 34 30 30 30 c h W n BT /F1 12 Tf 12 14 Td (NO) Tj ET Q",
            "q 10 10 m 30 10 l 34 10 34 30 30 30 c h W* f Q BT /F1 12 Tf 40 60 Td (NO) Tj ET"
        ] {
            XCTAssertNil(try PDFClipOperators.variants(Data(bad.utf8), allowUnclippedText: true), bad)
        }
    }
}
