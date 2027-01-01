import Foundation

/// An additional *restriction* on printing an already open encrypted file.
/// Some Quartz releases report high quality even for a low-only Standard grant.
/// Never grants access on its own. No passwords, decryption or PDF rewriting.
enum PDFPrintPolicy: Equatable {
    case fullQuality, lowQualityOnly, denied, unverified

    static func inspect(_ snapshot: URL) throws -> Self {
        try Task.checkCancellation()
        let bytes = try Data(contentsOf: snapshot, options: .alwaysMapped)
        let policy = inspect(bytes)
        try Task.checkCancellation()
        return policy
    }

    static func inspect(_ bytes: Data) -> Self {
        guard let bits = standardPermissionBits(in: bytes) else { return .unverified }
        guard bits & 4 != 0 else { return .denied }
        // ISO 32000-1 table 22. Bit 3 permits printing, bit 12 permits
        // high quality on revision 3 and later (reserved/set on revision 2).
        return bits & 2048 == 0 ? .lowQualityOnly : .fullQuality
    }

    static func standardPermissionBits(in bytes: Data) -> Int32? {
        guard bytes.startIndex == 0, bytes.count > 24 else { return nil }
        // Foundation may bridge the *entire* mapping to NSData even for a
        // ranged search. Copy at most the last KiB before calling range(of:).
        let suffix = Data(bytes.suffix(1024))
        guard let marker = suffix.range(of: Data("startxref".utf8), options: .backwards) else { return nil }
        let boundary = bytes.count - suffix.count + marker.lowerBound
        var tail = Reader(suffix, marker.upperBound, suffix.endIndex)
        guard let offset = try? tail.integer(), offset > 0, offset < boundary,
              tail.eof() else { return nil }
        var table = Reader(bytes, offset, boundary)
        guard let fields = try? table.permissions(before: offset),
              case .name("Standard")? = fields["Filter"],
              case let .integer(revision)? = fields["R"], (2...6).contains(revision),
              case let .integer(flags)? = fields["P"], let bits = Int32(exactly: flags),
              bits & 3 == 0,
              bits & 0xC0 == 0xC0,
              bits >> (revision == 2 ? 6 : 12) == -1 else { return nil }
        return bits
    }

    private enum Field {
        case integer(Int), name(String), ref(Int, Int), dictionary([String: Field]), other
    }

    private enum Parse: Error { case unsupported }

    /// Only follow the current classic cross-reference table. Do not search
    /// page streams, comments, strings or prior revisions for a plausible /P.
    /// Unsupported formats, duplicate declarations and resource limits fail closed.
    private struct Reader {
        let bytes: Data
        var pos: Int
        let end: Int

        init(_ bytes: Data, _ start: Int, _ limit: Int) {
            self.bytes = bytes
            pos = start
            end = limit
        }

        mutating func permissions(before offset: Int) throws -> [String: Field] {
            guard end - pos <= 4 * 1024 * 1024, try token() == "xref" else { throw Parse.unsupported }
            var entries = [Int: (Int, Int)]()
            while true {
                let first = try token()
                if first == "trailer" { break }
                let count = try integer()
                guard let base = Int(first), base >= 0, base <= Int(Int32.max),
                      count > 0, count <= 150_000 - entries.count else { throw Parse.unsupported }
                for number in base..<(base + count) {
                    if number % 1024 == 0 { try Task.checkCancellation() }
                    let address = try integer(), generation = try integer(), type = try token()
                    guard address >= 0, (0...65535).contains(generation), type == "f" || type == "n",
                          entries[number] == nil else { throw Parse.unsupported }
                    entries[number] = (type == "n" ? address : -1, generation)
                }
            }
            guard end - pos <= 131_072, case let .dictionary(trailer) = try value(0),
                  trailer["Prev"] == nil, trailer["XRefStm"] == nil,
                  case let .ref(root, generation)? = trailer["Root"], root > 0,
                  case let .integer(size)? = trailer["Size"], size == entries.count,
                  entries[0]?.0 == -1, entries.keys.allSatisfy({ $0 < size }),
                  let (rootAddress, actual) = entries[root], actual == generation,
                  rootAddress > 0, rootAddress < offset else { throw Parse.unsupported }
            var catalog = Reader(bytes, rootAddress, rootAddress + min(offset - rootAddress, 1024))
            guard try catalog.integer() == root, try catalog.integer() == generation,
                  try catalog.token() == "obj", try catalog.token() == "<<" else { throw Parse.unsupported }
            skip()
            guard pos == end else { throw Parse.unsupported }
            switch trailer["Encrypt"] {
            case .dictionary(let direct):
                return direct
            case let .ref(id, generation):
                guard id > 0, id < size, let (address, actual) = entries[id],
                      actual == generation, address > 0, address < offset else { throw Parse.unsupported }
                var ref = Reader(bytes, address, address + min(offset - address, 131_072))
                guard try ref.integer() == id, try ref.integer() == generation,
                      try ref.token() == "obj", case let .dictionary(fields) = try ref.value(0),
                      try ref.token() == "endobj" else { throw Parse.unsupported }
                return fields
            default:
                throw Parse.unsupported
            }
        }

        mutating func value(_ depth: Int) throws -> Field {
            guard depth <= 12 else { throw Parse.unsupported }
            let first = try token()
            switch first {
            case "<<":
                var dict = [String: Field]()
                while true {
                    let key = try token()
                    if key == ">>" { return .dictionary(dict) }
                    let name = String(key.dropFirst())
                    guard key.hasPrefix("/"), !name.contains("#"), dict[name] == nil,
                          dict.count < 256 else { throw Parse.unsupported }
                    dict[name] = try value(depth + 1)
                }
            case "[":
                while true {
                    skip()
                    if take(93) { return .other }
                    _ = try value(depth + 1)
                }
            case "(", "<":
                // Opaque literal or hex strings, including escaped parentheses.
                var nesting = 1
                while pos < end {
                    let b = bytes[pos]
                    pos += 1
                    if first == "<" {
                        if b == 62 { return .other }
                    } else if b == 92 {
                        guard pos < end else { throw Parse.unsupported }
                        pos += 1
                    } else if b == 40 {
                        nesting += 1
                    } else if b == 41 {
                        nesting -= 1
                        if nesting == 0 { return .other }
                    }
                }
                throw Parse.unsupported
            case "true", "false", "null": return .other
            default:
                if first.hasPrefix("/") { return .name(String(first.dropFirst())) }
                guard let n = Int(first) else { throw Parse.unsupported }
                let previous = pos
                if n > 0, let generation = try? integer(), (try? token()) == "R" {
                    return .ref(n, generation)
                }
                pos = previous
                return .integer(n)
            }
        }

        mutating func integer() throws -> Int {
            guard let n = Int(try token()) else { throw Parse.unsupported }
            return n
        }

        mutating func token() throws -> String {
            skip()
            guard pos < end else { throw Parse.unsupported }
            let start = pos, b = bytes[pos]
            pos += 1
            switch b {
            case 60, 62: _ = take(b)
            case 40, 41, 91, 93: break
            default:
                while pos < end {
                    let c = bytes[pos]
                    if space(c) || [37, 40, 41, 47, 60, 62, 91, 93].contains(c) { break }
                    guard pos - start < 128 else { throw Parse.unsupported }
                    pos += 1
                }
            }
            return String(decoding: bytes[start..<pos], as: UTF8.self)
        }

        private func space(_ c: UInt8) -> Bool {
            c == 0 || c == 9 || c == 10 || c == 12 || c == 13 || c == 32
        }

        mutating func take(_ c: UInt8) -> Bool {
            guard pos < end, bytes[pos] == c else { return false }
            pos += 1
            return true
        }

        mutating func skip() {
            while pos < end {
                if space(bytes[pos]) { pos += 1 }
                else if take(37) {
                    while pos < end && bytes[pos] != 10 && bytes[pos] != 13 { pos += 1 }
                } else { break }
            }
        }

        mutating func eof() -> Bool {
            while pos < end && space(bytes[pos]) { pos += 1 }
            guard bytes[pos...].starts(with: "%%EOF".utf8) else { return false }
            pos += 5
            while pos < end && space(bytes[pos]) { pos += 1 }
            return pos == end
        }
    }
}
