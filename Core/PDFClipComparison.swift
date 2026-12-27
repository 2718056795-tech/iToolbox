import Foundation

/// In-memory input for a second render only. The caller has already checked
/// document access and the page's content stream, and must compare both renders.
/// Never search inside binary streams for object headers or terminators.
enum PDFClipComparison {
    private static let streamLimit = 2 * 1024 * 1024

    static func replacingSingleStream(in source: Data, encodedLength: Int, flate: Bool,
                                      with content: Data) throws -> Data? {
        try Task.checkCancellation()
        guard (1...streamLimit).contains(encodedLength), encodedLength <= source.count,
              content.count <= streamLimit, let index = try Index(in: source) else { return nil }
        return try index.replacingSingleStream(encodedLength: encodedLength, flate: flate, with: content)
    }

    /// One immutable snapshot per conversion. Retain ranges and live xref
    /// columns, not decoded streams or a rewritten document for each page.
    struct Index: Sendable {
        private let bytes: [UInt8]
        private let streams: [Int: Stream]
        private let table: CrossReference

        init?(in source: Data) throws {
            try Task.checkCancellation()
            guard source.count <= 16 * 1024 * 1024 else { return nil }
            var parser = Parser(bytes: Array(source))
            do {
                let xref = try parser.readObjects()
                table = try parser.readTable(at: xref)
            } catch is Invalid {
                try Task.checkCancellation()
                return nil
            }
            try Task.checkCancellation()
            bytes = parser.bytes
            streams = parser.streams
        }

        private func target(length: Int, flate: Bool) -> Stream? {
            guard let stream = streams[length], stream.flate == flate else { return nil }
            return stream
        }

        /// Return exactly /Length bytes with zero-based indices. Leave any
        /// decompression and its output budget to the caller.
        func encodedStream(length: Int, flate: Bool) -> Data? {
            guard !Task.isCancelled, let stream = target(length: length, flate: flate) else { return nil }
            return Data(bytes[stream.payload])
        }

        func replacingSingleStream(encodedLength: Int, flate: Bool, with content: Data) throws -> Data? {
            try Task.checkCancellation()
            guard content.count <= streamLimit,
                  let stream = target(length: encodedLength, flate: flate) else { return nil }
            let header = "<< /Length \(content.count) >>\nstream\n"
            let delta = header.utf8.count + content.count + 1 - stream.body.count
            var result = Data()
            result.reserveCapacity(bytes.count + delta)
            result.append(contentsOf: bytes[..<stream.body.lowerBound])
            result.append(contentsOf: header.utf8)
            result.append(content)
            result.append(10)

            // Write in xref order, but move addresses according to physical
            // location. Object numbers need not follow file order.
            var copied = stream.body.upperBound
            if delta != 0 {
                for (index, row) in table.rows.enumerated() {
                    if index % 256 == 0 { try Task.checkCancellation() }
                    guard row.address > stream.body.upperBound else { continue }
                    result.append(contentsOf: bytes[copied..<row.column])
                    let updated = String(row.address + delta)
                    result.append(contentsOf: repeatElement(UInt8(48), count: 10 - updated.utf8.count))
                    result.append(contentsOf: updated.utf8)
                    copied = row.column + 10
                }
                result.append(contentsOf: bytes[copied..<table.field.lowerBound])
                result.append(contentsOf: String(table.offset + delta).utf8)
                copied = table.field.upperBound
            }
            result.append(contentsOf: bytes[copied...])
            try Task.checkCancellation()
            return result
        }
    }

    private struct Stream: Sendable {
        let body: Range<Int>
        let payload: Range<Int>
        let flate: Bool
    }

    private struct CrossReference: Sendable {
        let offset: Int
        let field: Range<Int>
        let rows: [(column: Int, address: Int)]
    }

    private enum Invalid: Error { case pdf }
    private enum Value {
        case integer(Int), reference(Int), name(String), dictionary([String: Value]), other
    }

    private struct Parser {
        let bytes: [UInt8]
        var offset = 0
        var tokens = 0
        var addresses = [Int: Int]()
        var references = Set<Int>()
        var catalogs = Set<Int>()
        var streams = [Int: Stream]()

        static let excluded: Set<String> = [
            "/Encrypt", "/EncryptMetadata", "/Crypt", "/Sig", "/SigFlags", "/ByteRange",
            "/DocMDP", "/FieldMDP", "/DocTimeStamp", "/SigRef", "/Perms", "/Linearized",
            "/Prev", "/XRefStm", "/XRef", "/ObjStm"
        ]

        mutating func readObjects() throws -> Int {
            guard bytes.count >= 9, (bytes.starts(with: "%PDF-1.".utf8) && (48...55).contains(bytes[7]))
                    || bytes.starts(with: "%PDF-2.0".utf8) else { throw Invalid.pdf }
            offset = 8
            guard try lineEnd() else { throw Invalid.pdf }

            var seenLengths = Set<Int>()
            while true {
                try skip()
                let start = offset
                let first = try token()
                if first == "xref" { return start }
                guard let id = Int(first), (1..<20_000).contains(id), addresses[id] == nil,
                      try token() == "0", try token() == "obj" else { throw Invalid.pdf }
                addresses[id] = start
                try skip()
                let body = offset
                let object = try value()
                var end = try token()
                if end == "stream" {
                    guard case let .dictionary(fields) = object,
                          case let .integer(size)? = fields["/Length"],
                          try lineEnd(), size <= bytes.count - offset else { throw Invalid.pdf }
                    let payload = offset..<(offset + size)
                    offset = payload.upperBound
                    // At most one EOL may separate the counted payload from
                    // endstream. Never trim uncounted spaces from stream data.
                    _ = newline()
                    let terminator = offset
                    guard bytes[offset...].starts(with: "endstream".utf8),
                          try token() == "endstream" else { throw Invalid.pdf }
                    if (1...streamLimit).contains(size) {
                        // Count even unsupported dictionaries. A second or
                        // third occurrence permanently rules out this length.
                        if !seenLengths.insert(size).inserted {
                            streams[size] = nil
                        } else if fields.count == 1 {
                            streams[size] = Stream(body: body..<terminator, payload: payload, flate: false)
                        } else if fields.count == 2, case .name("/FlateDecode")? = fields["/Filter"] {
                            streams[size] = Stream(body: body..<terminator, payload: payload, flate: true)
                        }
                    }
                    end = try token()
                } else if case let .dictionary(fields) = object, case .name("/Catalog")? = fields["/Type"] {
                    catalogs.insert(id)
                }
                guard end == "endobj" else { throw Invalid.pdf }
            }
        }

        mutating func readTable(at xref: Int) throws -> CrossReference {
            guard try token() == "0", let count = Int(try token()), (2...20_000).contains(count),
                  try lineEnd() else { throw Invalid.pdf }
            var rows = [(column: Int, address: Int)]()
            rows.reserveCapacity(addresses.count)
            for id in 0..<count {
                if id % 256 == 0 { try Task.checkCancellation() }
                let column = offset
                let address = try digits(10)
                guard take(32) else { throw Invalid.pdf }
                let generation = try digits(5)
                guard take(32), generation <= 65_535 else { throw Invalid.pdf }
                let used = take(110) // n
                guard used || take(102), try lineEnd() else { throw Invalid.pdf }
                if !used || address == 0 {
                    // Some producers emit unused slots as 0000000000 00000 n.
                    guard addresses[id] == nil, used ? generation == 0 : address < count else { throw Invalid.pdf }
                    continue
                }
                guard generation == 0, addresses[id] == address else { throw Invalid.pdf }
                rows.append((column, address))
            }
            guard rows.count == addresses.count, try token() == "trailer",
                  case let .dictionary(trailer) = try value(),
                  case .integer(count)? = trailer["/Size"],
                  case let .reference(root)? = trailer["/Root"], catalogs.contains(root),
                  references.allSatisfy({ addresses[$0] != nil }),
                  try token() == "startxref" else { throw Invalid.pdf }
            try skip()
            let field = offset
            guard Int(try token()) == xref else { throw Invalid.pdf }
            let suffix = offset
            try whitespace()
            guard bytes[offset...].starts(with: "%%EOF".utf8) else { throw Invalid.pdf }
            offset += 5
            try whitespace()
            guard offset == bytes.count else { throw Invalid.pdf }
            return CrossReference(offset: xref, field: field..<suffix, rows: rows)
        }

        mutating func value(_ depth: Int = 0) throws -> Value {
            guard depth < 32 else { throw Invalid.pdf }
            let part = try token()
            switch part {
            case "<<":
                var fields = [String: Value]()
                while true {
                    let key = try token()
                    if key == ">>" { return .dictionary(fields) }
                    guard key.hasPrefix("/"), fields[key] == nil, fields.count < 1024 else { throw Invalid.pdf }
                    fields[key] = try value(depth + 1)
                }
            case "[":
                while true {
                    try skip()
                    if take(93) { return .other }
                    _ = try value(depth + 1)
                }
            case "(", "<":
                try string(hex: part == "<")
                return .other
            case "true", "false", "null": return .other
            default:
                if part.hasPrefix("/") { return .name(part) }
                guard let number = Int(part), number >= 0 else {
                    guard part.utf8.allSatisfy({ (48...57).contains($0) || $0 == 45 || $0 == 46 || $0 == 43 }),
                          Double(part)?.isFinite == true else { throw Invalid.pdf }
                    return .other
                }
                let saved = offset
                try skip()
                if offset < bytes.count, (48...57).contains(bytes[offset]) {
                    let generation = try token()
                    try skip()
                    if offset < bytes.count, bytes[offset] == 82 {
                        guard (1..<20_000).contains(number), generation == "0", try token() == "R"
                        else { throw Invalid.pdf }
                        references.insert(number)
                        return .reference(number)
                    }
                }
                offset = saved
                return .integer(number)
            }
        }

        mutating func token() throws -> String {
            tokens += 1
            guard tokens <= 1_000_000 else { throw Invalid.pdf }
            if tokens % 512 == 0 { try Task.checkCancellation() }
            try skip()
            guard offset < bytes.count else { throw Invalid.pdf }
            let start = offset, byte = bytes[offset]
            offset += 1
            switch byte {
            case 60, 62: _ = take(byte)
            case 40, 41, 91, 93: break
            default:
                while offset < bytes.count {
                    let c = bytes[offset]
                    if space(c) || [37, 40, 41, 47, 60, 62, 91, 93].contains(c) { break }
                    guard offset - start < 256 else { throw Invalid.pdf }
                    offset += 1
                }
            }
            let word = String(decoding: bytes[start..<offset], as: UTF8.self)
            // Reject escaped PDF names rather than overlooking a disguised key.
            if byte == 47 && (word == "/" || word.contains("#") || Self.excluded.contains(word)) {
                throw Invalid.pdf
            }
            return word
        }

        mutating func string(hex: Bool) throws {
            var level = 1
            while offset < bytes.count {
                // Backslash escapes can advance the cursor by two.
                if offset % 16_384 < 2 { try Task.checkCancellation() }
                let c = bytes[offset]
                offset += 1
                if hex {
                    if c == 62 { return }
                    guard space(c) || (48...57).contains(c) || (65...70).contains(c) || (97...102).contains(c)
                    else { throw Invalid.pdf }
                } else if c == 92 {
                    guard offset < bytes.count else { throw Invalid.pdf }
                    offset += 1
                } else if c == 40 {
                    level += 1
                } else if c == 41 {
                    level -= 1
                    if level == 0 { return }
                }
            }
            throw Invalid.pdf
        }

        mutating func digits(_ width: Int) throws -> Int {
            guard bytes.count - offset >= width else { throw Invalid.pdf }
            var value = 0
            for c in bytes[offset..<(offset + width)] {
                guard (48...57).contains(c) else { throw Invalid.pdf }
                value = value * 10 + Int(c - 48)
            }
            offset += width
            return value
        }

        func space(_ c: UInt8) -> Bool {
            c == 0 || c == 9 || c == 10 || c == 12 || c == 13 || c == 32
        }

        mutating func take(_ c: UInt8) -> Bool {
            guard offset < bytes.count, bytes[offset] == c else { return false }
            offset += 1
            return true
        }

        mutating func lineEnd() throws -> Bool {
            while take(32) || take(9) {
                if offset % 16_384 == 0 { try Task.checkCancellation() }
            }
            return newline()
        }

        mutating func newline() -> Bool {
            if take(13) {
                _ = take(10)
                return true
            }
            return take(10)
        }

        mutating func whitespace() throws {
            while offset < bytes.count && space(bytes[offset]) {
                if offset % 16_384 == 0 { try Task.checkCancellation() }
                offset += 1
            }
        }

        mutating func skip() throws {
            try whitespace()
            while take(37) {
                while offset < bytes.count && bytes[offset] != 13 && bytes[offset] != 10 {
                    if offset % 16_384 == 0 { try Task.checkCancellation() }
                    offset += 1
                }
                try whitespace()
            }
        }
    }
}
