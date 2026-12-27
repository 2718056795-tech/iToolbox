#if targetEnvironment(simulator)
import CoreText
import Foundation

/// PDFKit on the simulator extracts 中 from an embedded font. A bare
/// STSong-Light run can paint and still be missing from page.string.
enum CIDFontFixture {
    struct Face {
        let code: String
        let bytes: Data
        let width: Int
    }

    static let face: Face = {
        do { return try load() }
        catch { fatalError("CID fixture font: \(error)") }
    }()

    static func type0(descendant: Int, toUnicode: Int) -> String {
        "<< /Type /Font /Subtype /Type0 /BaseFont /ITBSans /Encoding /Identity-H /DescendantFonts [\(descendant) 0 R] /ToUnicode \(toUnicode) 0 R >>"
    }

    static func descendant(descriptor: Int) -> String {
        let glyph = Int(face.code, radix: 16) ?? 0
        return "<< /Type /Font /Subtype /CIDFontType2 /BaseFont /ITBSans /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /FontDescriptor \(descriptor) 0 R /CIDToGIDMap /Identity /DW 1000 /W [\(glyph) [\(face.width)]] >>"
    }

    static func toUnicode() -> String {
        """
        /CIDInit /ProcSet findresource begin 12 dict begin begincmap
        /CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def
        /CMapName /TestUnicode def /CMapType 2 def
        1 begincodespacerange <0000> <FFFF> endcodespacerange
        1 beginbfchar <\(face.code)> <4E2D> endbfchar
        endcmap CMapName currentdict /CMap defineresource pop end end
        """
    }

    static func descriptor(file: Int) -> String {
        "<< /Type /FontDescriptor /FontName /ITBSans /Flags 4 /FontBBox [0 -200 1000 900] /ItalicAngle 0 /Ascent 880 /Descent -120 /CapHeight 700 /StemV 80 /FontFile2 \(file) 0 R >>"
    }

    static func appendObject(_ id: Int, _ body: String, to data: inout Data, xref: inout String) {
        xref += String(format: "%010d 00000 n \n", data.count)
        data.append(Data("\(id) 0 obj\n\(body)\nendobj\n".utf8))
    }

    static func appendFontFile(_ id: Int, to data: inout Data, xref: inout String) {
        xref += String(format: "%010d 00000 n \n", data.count)
        data.append(Data("\(id) 0 obj\n<< /Length \(face.bytes.count) /Length1 \(face.bytes.count) >>\nstream\n".utf8))
        data.append(face.bytes)
        data.append(Data("\nendstream\nendobj\n".utf8))
    }

    private static func load() throws -> Face {
        let font = CTFontCreateWithName("PingFangSC-Regular" as CFString, 24, nil)
        var chars: [UniChar] = [0x4E2D]
        var glyphs: [CGGlyph] = [0]
        guard CTFontGetGlyphsForCharacters(font, &chars, &glyphs, 1), glyphs[0] != 0 else {
            throw Failure.glyph
        }
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyphs, &advance, 1)
        let units = CTFontGetUnitsPerEm(font)
        let width = max(1, Int((advance.width * 1000 / CGFloat(units)).rounded()))
        guard let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL else { throw Failure.file }
        let raw = try Data(contentsOf: url)
        let ttf = try faceData(raw, postScript: "PingFangSC-Regular")
        let subset = try subset(ttf, glyph: glyphs[0])
        return Face(code: String(format: "%04X", glyphs[0]), bytes: subset, width: width)
    }

    private enum Failure: Error { case glyph, file, font }

    private static func faceData(_ data: Data, postScript: String) throws -> Data {
        if data.starts(with: Data("ttcf".utf8)) {
            let count = Int(read32(data, 8))
            for index in 0..<count {
                let start = Int(read32(data, 12 + index * 4))
                let slice = try sliceFace(data, start: start)
                if postScriptName(slice) == postScript { return slice }
            }
            throw Failure.font
        }
        return data
    }

    private static func sliceFace(_ data: Data, start: Int) throws -> Data {
        let tables = Int(read16(data, start + 4))
        var end = start + 12 + tables * 16
        for index in 0..<tables {
            let entry = start + 12 + index * 16
            let offset = Int(read32(data, entry + 8))
            let length = Int(read32(data, entry + 12))
            end = max(end, offset + length)
        }
        guard start >= 0, end <= data.count, start < end else { throw Failure.font }
        // Table offsets inside a TTC are file offsets. Rebase them to a standalone face.
        var face = Data(data[start..<end])
        for index in 0..<tables {
            let entry = 12 + index * 16
            let offset = Int(read32(face, entry + 8)) - start
            write32(&face, entry + 8, UInt32(offset))
        }
        return face
    }

    private static func postScriptName(_ data: Data) -> String? {
        guard let name = table(data, "name") else { return nil }
        let count = Int(read16(data, name + 2))
        let storage = name + Int(read16(data, name + 4))
        for index in 0..<count {
            let record = name + 6 + index * 12
            let platform = read16(data, record)
            let nameID = read16(data, record + 6)
            guard nameID == 6, platform == 1 || platform == 3 else { continue }
            let length = Int(read16(data, record + 8))
            let offset = storage + Int(read16(data, record + 10))
            guard offset + length <= data.count else { continue }
            let raw = data[offset..<(offset + length)]
            if platform == 1 { return String(bytes: raw, encoding: .macOSRoman) }
            var units = [UInt16]()
            var cursor = offset
            while cursor + 1 < offset + length {
                units.append(read16(data, cursor))
                cursor += 2
            }
            return String(utf16CodeUnits: units, count: units.count)
        }
        return nil
    }

    private static func subset(_ data: Data, glyph: CGGlyph) throws -> Data {
        guard let glyf = table(data, "glyf"), let loca = table(data, "loca"),
              let head = table(data, "head"), let maxp = table(data, "maxp") else {
            guard data.count < 6_000_000 else { throw Failure.font }
            return data
        }
        let glyphs = Int(read16(data, maxp + 4))
        let longLoca = read16(data, head + 50) == 1
        var keep = Set<Int>([0, Int(glyph)])
        var pending = [Int(glyph), 0]
        while let current = pending.popLast() {
            for component in components(data, glyf: glyf, loca: loca, long: longLoca, glyph: current, count: glyphs) {
                if keep.insert(component).inserted { pending.append(component) }
            }
        }
        var packed = Data()
        var offsets = [UInt32](repeating: 0, count: glyphs + 1)
        for index in 0..<glyphs {
            offsets[index] = UInt32(packed.count)
            if keep.contains(index) {
                let span = glyphSpan(data, loca: loca, long: longLoca, glyph: index)
                packed.append(data[span])
                while packed.count % 4 != 0 { packed.append(0) }
            }
        }
        offsets[glyphs] = UInt32(packed.count)
        var locaData = Data()
        if longLoca {
            for offset in offsets { append32(&locaData, offset) }
        } else {
            for offset in offsets { append16(&locaData, UInt16(offset / 2)) }
        }
        return try rebuild(data, replacements: ["glyf": packed, "loca": locaData])
    }

    private static func components(_ data: Data, glyf: Int, loca: Int, long: Bool, glyph: Int, count: Int) -> [Int] {
        let span = glyphSpan(data, loca: loca, long: long, glyph: glyph)
        guard span.count >= 10, Int16(bitPattern: read16(data, span.lowerBound)) < 0 else { return [] }
        var cursor = span.lowerBound + 10
        var found = [Int]()
        while cursor + 4 <= span.upperBound {
            let flags = read16(data, cursor)
            let component = Int(read16(data, cursor + 2))
            if component < count { found.append(component) }
            cursor += 4
            cursor += (flags & 1) != 0 ? 4 : 2
            if (flags & 8) != 0 { cursor += 2 }
            else if (flags & 64) != 0 { cursor += 4 }
            else if (flags & 128) != 0 { cursor += 8 }
            if (flags & 32) == 0 { break }
        }
        return found
    }

    private static func glyphSpan(_ data: Data, loca: Int, long: Bool, glyph: Int) -> Range<Int> {
        let start: Int
        let end: Int
        if long {
            start = Int(read32(data, loca + glyph * 4))
            end = Int(read32(data, loca + glyph * 4 + 4))
        } else {
            start = Int(read16(data, loca + glyph * 2)) * 2
            end = Int(read16(data, loca + glyph * 2 + 2)) * 2
        }
        let glyf = table(data, "glyf") ?? 0
        return (glyf + start)..<(glyf + end)
    }

    private static func rebuild(_ data: Data, replacements: [String: Data]) throws -> Data {
        let tables = Int(read16(data, 4))
        var entries = [(tag: String, bytes: Data)]()
        for index in 0..<tables {
            let entry = 12 + index * 16
            let tag = String(bytes: data[entry..<(entry + 4)], encoding: .ascii) ?? ""
            if let replacement = replacements[tag] {
                entries.append((tag, replacement))
            } else {
                let offset = Int(read32(data, entry + 8))
                let length = Int(read32(data, entry + 12))
                entries.append((tag, Data(data[offset..<(offset + length)])))
            }
        }
        entries.sort { $0.tag < $1.tag }
        var output = Data()
        append32(&output, read32(data, 0))
        append16(&output, UInt16(entries.count))
        var power = 1
        var log = 0
        while power * 2 <= entries.count { power *= 2; log += 1 }
        append16(&output, UInt16(power * 16))
        append16(&output, UInt16(log))
        append16(&output, UInt16(entries.count * 16 - power * 16))
        var offset = 12 + entries.count * 16
        var records = Data()
        var body = Data()
        for entry in entries {
            var padded = entry.bytes
            while padded.count % 4 != 0 { padded.append(0) }
            records.append(Data(entry.tag.utf8))
            append32(&records, checksum(padded))
            append32(&records, UInt32(offset))
            append32(&records, UInt32(entry.bytes.count))
            body.append(padded)
            offset += padded.count
        }
        output.append(records)
        output.append(body)
        return output
    }

    private static func table(_ data: Data, _ tag: String) -> Int? {
        let tables = Int(read16(data, 4))
        let needle = Data(tag.utf8)
        for index in 0..<tables {
            let entry = 12 + index * 16
            if data[entry..<(entry + 4)] == needle { return Int(read32(data, entry + 8)) }
        }
        return nil
    }

    private static func checksum(_ data: Data) -> UInt32 {
        var sum: UInt32 = 0
        var offset = 0
        while offset < data.count {
            sum = sum &+ read32(data, offset)
            offset += 4
        }
        return sum
    }

    private static func read16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) << 8 | UInt16(data[offset + 1])
    }

    private static func read32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(read16(data, offset)) << 16 | UInt32(read16(data, offset + 2))
    }

    private static func write32(_ data: inout Data, _ offset: Int, _ value: UInt32) {
        data[offset] = UInt8(value >> 24)
        data[offset + 1] = UInt8((value >> 16) & 0xff)
        data[offset + 2] = UInt8((value >> 8) & 0xff)
        data[offset + 3] = UInt8(value & 0xff)
    }

    private static func append16(_ data: inout Data, _ value: UInt16) {
        data.append(UInt8(value >> 8))
        data.append(UInt8(value & 0xff))
    }

    private static func append32(_ data: inout Data, _ value: UInt32) {
        append16(&data, UInt16(value >> 16))
        append16(&data, UInt16(value & 0xffff))
    }
}
#endif
