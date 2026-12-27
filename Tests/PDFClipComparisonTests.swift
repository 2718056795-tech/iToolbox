import Foundation
import XCTest
@testable import ToolboxCore

final class PDFClipComparisonTests: XCTestCase {
    private let original = Data("q 0 0 320 180 re W n 1 1 12 12 re f Q".utf8)
    private let paint = Data("q 1 1 12 12 re f Q".utf8)
    // zlib-compressed bytes of the same drawing, including binary zeroes.
    private let compressed = Data([120, 156, 43, 84, 48, 0, 66, 99, 35, 3, 5, 67, 11, 3, 133, 162, 84, 133, 112,
                                   133, 60, 5, 67, 16, 52, 2, 33, 160, 64, 154, 66, 32, 0, 148, 19, 8, 18])

    private func stream(_ body: Data, fields: String? = nil, crlf: Bool = false) -> Data {
        let eol = crlf ? "\r\n" : "\n"
        let dictionary = fields ?? " /Length \(body.count) "
        return Data("<<\(dictionary)>>\(eol)stream\(eol)".utf8) + body + Data("\(eol)endstream".utf8)
    }

    // Build both input and expected output from complete objects. Physical
    // order differs from xref order, and unrelated bytes are not all UTF-8.
    private func pdf(_ target: Data, other: Data? = nil, trailer: String = "",
                     catalog: String = "", count: Int = 7, crlf: Bool = false, extra: [Data] = []) -> Data {
        let eol = crlf ? "\r\n" : "\n"
        let decoy = Data([0, 255, 137]) + Data("\nendstream\nendobj\nxref\n4 0 obj\n<</Length 37>>stream\n".utf8)
        var objects: [(Int, Data)] = [
            (1, Data("<</Type/Catalog/Pages 2 0 R\(catalog)>>".utf8)),
            (6, other ?? stream(decoy)),
            (4, target),
            (2, Data("<</Type/Pages/Kids[3 0 R]/Count 1>>".utf8)),
            (3, Data("<</Type/Page/Parent 2 0 R/MediaBox[0 0 320 180]/Resources<<>>/Contents 4 0 R>>".utf8)),
            (5, Data(#"<</Title(Report \(sample\) (draft))/Producer<436F617374>>>"#.utf8))
        ]
        for (i, object) in extra.enumerated() { objects.append((7 + i, object)) }
        let count = max(count, 7 + extra.count)
        var bytes = Data("%PDF-1.7\(eol)%".utf8) + Data([226, 227, 207, 211]) + Data(eol.utf8)
        var offsets = [Int: Int]()
        for (id, object) in objects {
            offsets[id] = bytes.count
            bytes += Data("\(id) 0 obj\(eol)".utf8) + object + Data("\(eol)endobj\(eol)".utf8)
        }
        let location = bytes.count
        let lineEnd = crlf ? eol : " \n"
        var table = "xref\(eol)0 \(count)\(eol)0000000000 65535 f\(lineEnd)"
        for number in 1..<count {
            table += String(format: "%010d 00000 n", offsets[number] ?? 0) + lineEnd
        }
        table += "trailer\(eol)<</Size \(count)/Root 1 0 R/Info 5 0 R/ID[<AA><BB>]\(trailer)>>\(eol)"
        table += "startxref\(eol)\(location)\(eol)%%EOF\(eol)"
        bytes += Data(table.utf8)
        return bytes
    }

    private func replace(_ source: Data, length: Int? = nil, flate: Bool = false,
                         content: Data? = nil) throws -> Data? {
        try PDFClipComparison.replacingSingleStream(in: source, encodedLength: length ?? original.count,
                                                    flate: flate, with: content ?? paint)
    }

    func testIndexReturnsZeroBasedEncodedBytesAndReusesTheOriginalForEachReplacement() throws {
        let packed = stream(compressed, fields: "/Filter/FlateDecode/Length \(compressed.count)", crlf: true)
        let plain = paint + Data([32, 13, 10])
        let source = pdf(packed, other: stream(plain), count: 9)
        let slice = (Data([0, 1]) + source).dropFirst(2)
        XCTAssertEqual(slice.startIndex, 2)
        let index = try XCTUnwrap(PDFClipComparison.Index(in: slice))
        var raw = try XCTUnwrap(index.encodedStream(length: compressed.count, flate: true))
        XCTAssertEqual(raw.startIndex, 0)
        XCTAssertEqual(raw, compressed)
        raw[0] = 0
        let second = try XCTUnwrap(index.encodedStream(length: plain.count, flate: false))
        XCTAssertEqual(second.startIndex, 0)
        XCTAssertEqual(second, plain)
        XCTAssertNil(index.encodedStream(length: plain.count, flate: true))
        XCTAssertNil(index.encodedStream(length: compressed.count, flate: false))
        XCTAssertNil(try index.replacingSingleStream(encodedLength: compressed.count, flate: false, with: paint))

        let replacement = (Data([255]) + paint).dropFirst()
        let firstPDF = try XCTUnwrap(index.replacingSingleStream(encodedLength: compressed.count, flate: true,
                                                                 with: replacement))
        XCTAssertEqual(firstPDF.startIndex, 0)
        XCTAssertEqual(firstPDF, pdf(stream(paint), other: stream(plain), count: 9))
        // Change the physically earlier stream. The compressed object and
        // its original CRLF delimiters must still be present in this output.
        XCTAssertEqual(try index.replacingSingleStream(encodedLength: plain.count, flate: false, with: original),
                       pdf(packed, other: stream(original), count: 9))
        XCTAssertEqual(try index.replacingSingleStream(encodedLength: plain.count, flate: false, with: plain), source)
        XCTAssertEqual(index.encodedStream(length: compressed.count, flate: true), compressed)
    }

    func testAmbiguousLengthsStayExcludedAcrossFiltersAndThirdOccurrences() throws {
        XCTAssertEqual(compressed.count, original.count)
        let packed = stream(compressed, fields: "/Length \(compressed.count)/Filter/FlateDecode")
        let unsupported = stream(original, fields: "/Length \(original.count)/Type/XObject")
        for duplicate in [packed, unsupported, stream(original)] {
            for tail in [[stream(paint)], [stream(paint), stream(original)]] {
                let source = pdf(stream(original), other: duplicate, extra: tail)
                let index = try XCTUnwrap(PDFClipComparison.Index(in: source))
                for flate in [true, false] {
                    XCTAssertNil(index.encodedStream(length: original.count, flate: flate))
                    XCTAssertNil(try index.replacingSingleStream(encodedLength: original.count, flate: flate, with: paint))
                }
                XCTAssertEqual(index.encodedStream(length: paint.count, flate: false), paint)
            }
        }
        let index = try XCTUnwrap(PDFClipComparison.Index(in: pdf(unsupported, other: stream(paint))))
        XCTAssertNil(index.encodedStream(length: original.count, flate: false))
        XCTAssertEqual(index.encodedStream(length: paint.count, flate: false), paint)
    }

    func testGrowthAndShrinkRebuildEveryPhysicalOffsetWithoutChangingOtherBytes() throws {
        let source = pdf(stream(original), count: 9)
        let enlarged = paint + Data(repeating: 32, count: 900)
        let result = try XCTUnwrap(replace(source, content: enlarged))
        XCTAssertEqual(result, pdf(stream(enlarged), count: 9))
        XCTAssertEqual(try replace(result, length: enlarged.count), pdf(stream(paint), count: 9))
        XCTAssertEqual(source, pdf(stream(original), count: 9))
        // Logical offsets are relative to the PDF header, including Data slices.
        let slice = (Data([1, 2]) + source).dropFirst(2)
        XCTAssertEqual(try replace(slice), pdf(stream(paint), count: 9))
    }

    func testFlateBothKeyOrdersTightDelimitersAndCRLF() throws {
        for fields in ["/Filter/FlateDecode/Length \(compressed.count)",
                       "/Length\r\n\(compressed.count)/Filter\n/FlateDecode"] {
            let input = pdf(stream(compressed, fields: fields, crlf: true), crlf: true)
            XCTAssertEqual(try replace(input, length: compressed.count, flate: true), pdf(stream(paint), crlf: true))
            XCTAssertNil(try replace(input, length: compressed.count))
        }
        XCTAssertNil(try replace(pdf(stream(original)), flate: true))
    }

    func testExactPayloadBoundariesAndUnusedSlots() throws {
        let header = Data("<</Length\n\(original.count)>>stream\n".utf8)
        let ending = Data("\nendstream".utf8)
        let input = pdf(header + original + ending, count: 8)
        XCTAssertEqual(try replace(input), pdf(stream(paint), count: 8))
        XCTAssertNil(try replace(pdf(header + original + Data([32]) + ending)))
        XCTAssertNil(try replace(pdf(stream(original), catalog: "/Extra 7 0 R", count: 8)))
        let tooLarge = Data(repeating: 32, count: 2 * 1024 * 1024 + 1)
        XCTAssertNil(try replace(pdf(stream(tooLarge)), length: tooLarge.count))
    }

    func testAmbiguousLengthIndirectLengthAndAdditionalStreamAttributesFailClosed() throws {
        let size = original.count
        for fields in ["/Length \(size) /Length \(size)", "/Length \(size)/F(foo)",
                       "/Length \(size)/DecodeParms<<>>", "/Length \(size)/Filter/ASCII85Decode",
                       "/Length 5 0 R", "/Length \(size - 1)", "/Length \(size + 3)",
                       "/Length 99999999999999999999999999", "/Length -1", "/Length(\(size))"] {
            XCTAssertNil(try replace(pdf(stream(original, fields: fields))), fields)
        }
        for fields in ["/Length \(size)/Filter[/FlateDecode]", "/Length \(size)/Filter/Fl",
                       "/Length \(size)/Filter/FlateDecode/DecodeParms null"] {
            XCTAssertNil(try replace(pdf(stream(compressed, fields: fields)), flate: true), fields)
        }
        XCTAssertNil(try replace(pdf(stream(original), other: stream(original))))
        XCTAssertNil(try replace(pdf(stream(original), other: stream(original, fields: "/Type/XObject/Length \(size)"))))
        XCTAssertNil(try replace(pdf(stream(original)), length: size + 1))
    }

    func testRejectsProtectedSignedLinearizedAndNonClassicDeclarations() throws {
        let object = stream(original)
        for fields in ["/Encrypt 5 0 R", "/En#63rypt 5 0 R", "/Prev 27", "/XRefStm 100",
                       "/Root 1 0 R", "/Size 7", "/Something<</Encrypt<<>>>>"] {
            XCTAssertNil(try PDFClipComparison.Index(in: pdf(object, trailer: fields)), fields)
            XCTAssertNil(try replace(pdf(object, trailer: fields)), fields)
        }
        for fields in ["/Linearized 1", "/AcroForm<</SigFlags 1>>", "/FT/Sig", "/Type/DocTimeStamp",
                       "/ByteRange[0 1 2 3]", "/Perms<</DocMDP 5 0 R>>", "/S#69g null"] {
            XCTAssertNil(try PDFClipComparison.Index(in: pdf(object, catalog: fields)), fields)
            XCTAssertNil(try replace(pdf(object, catalog: fields)), fields)
        }
        for kind in ["XRef", "ObjStm"] {
            let other = stream(Data("other".utf8), fields: "/Type/\(kind)/Length 5")
            XCTAssertNil(try replace(pdf(object, other: other)))
        }
    }

    func testBrokenObjectMapAndTrailingRevisionsDoNotProduceAComparison() throws {
        let input = pdf(stream(original))
        func changed(_ old: String, _ new: String) throws -> Data {
            var data = input
            let range = try XCTUnwrap(data.range(of: Data(old.utf8), options: .backwards))
            data.replaceSubrange(range, with: new.utf8)
            return data
        }
        for (old, new) in [("4 0 obj", "4 1 obj"), ("6 0 obj", "4 0 obj"), ("4 0 R", "9 0 R"),
                           ("/Size 7", "/Size 8"), ("/Root 1", "/Root 2"), ("endstream", "endstrEam"),
                           ("00000 n", "00001 n"), ("00000 n", "00000 f"), ("00000 n", "00000 x"),
                           ("xref\n0 7", "xref\n1 7"), ("xref\n0 7", "xref\n0 6"),
                           ("trailer", "7 1\n0000000000 00000 n \ntrailer"), ("startxref\n", "startxref\n9")] {
            let invalid = try changed(old, new)
            XCTAssertNil(try PDFClipComparison.Index(in: invalid), old)
            XCTAssertNil(try replace(invalid), old)
        }
        let firstEntry = try XCTUnwrap(input.range(of: Data("65535 f \n".utf8))).upperBound
        for id in [1, 4, 5] {
            var data = input
            let start = firstEntry + (id - 1) * 20
            data.replaceSubrange(start..<(start + 10), with: "0000000000".utf8)
            XCTAssertNil(try replace(data))
        }
        XCTAssertNil(try replace(input + input))
        XCTAssertNil(try replace(input + Data("xref\n0 1\n0000000000 65535 f \n".utf8)))
        for n in 0..<(input.count - 1) { XCTAssertNil(try replace(input.prefix(n)), "prefix \(n)") }
    }

    func testLimitsAndCancellation() async throws {
        let input = pdf(stream(original))
        let limit = Data(repeating: 32, count: 2 * 1024 * 1024)
        XCTAssertEqual(try replace(input, content: limit), pdf(stream(limit)))
        XCTAssertNil(try replace(input, content: limit + Data([32])))
        XCTAssertNil(try replace(Data(repeating: 32, count: 16 * 1024 * 1024 + 1)))
        XCTAssertNil(try replace(Data()))
        for length in [Int.min, -1, 0, Int.max] { XCTAssertNil(try replace(input, length: length)) }
        XCTAssertNotNil(try replace(pdf(stream(original), count: 20_000)))
        XCTAssertNil(try replace(pdf(stream(original), count: 20_001)))
        let length = original.count
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try PDFClipComparison.replacingSingleStream(in: input, encodedLength: length,
                                                               flate: false, with: Data("q Q".utf8))
        }
        do {
            _ = try await task.value
            XCTFail("Cancellation must propagate")
        } catch is CancellationError {}
    }

    func testIndexLimitsAndCancellationBeforeAndAfterParsing() async throws {
        let limit = Data(repeating: 32, count: 2 * 1024 * 1024)
        let oversized = limit + Data([32])
        let source = pdf(stream(limit), other: stream(oversized))
        let index = try XCTUnwrap(PDFClipComparison.Index(in: source))
        XCTAssertEqual(index.encodedStream(length: limit.count, flate: false), limit)
        XCTAssertNil(try index.replacingSingleStream(encodedLength: limit.count, flate: false, with: oversized))
        for length in [Int.min, -1, 0, oversized.count, Int.max] {
            XCTAssertNil(index.encodedStream(length: length, flate: false))
            XCTAssertNil(try index.replacingSingleStream(encodedLength: length, flate: false, with: paint))
        }
        for duringInit in [true, false] {
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                if duringInit {
                    _ = try PDFClipComparison.Index(in: source)
                } else {
                    _ = try index.replacingSingleStream(encodedLength: limit.count, flate: false, with: limit)
                }
            }
            do {
                try await task.value
                XCTFail("Index operation ignored cancellation")
            } catch is CancellationError {}
        }
        XCTAssertEqual(index.encodedStream(length: limit.count, flate: false), limit)
    }
}
