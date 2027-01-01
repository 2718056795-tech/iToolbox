import Foundation

/// Only infer TAR from a complete first header. Explicit TAR names still go
/// through the archive reader, including older formats without ustar magic.
enum ArchiveTarHeader {
    static let length = 512

    static func matches(_ data: Data) -> Bool {
        guard data.count >= length else { return false }
        let header = data.prefix(length)
        let magic = header.dropFirst(257).prefix(8)
        // POSIX/PAX, GNU and the space-padded variant read by SWCompression.
        guard magic.elementsEqual("ustar\u{0}00".utf8) || magic.elementsEqual("ustar  \0".utf8)
                || magic.elementsEqual("ustar 00".utf8) else { return false }
        return bodySize(header) != nil && validChecksum(header)
    }

    // TarReader reads the body before invoking its callback. Peek at the
    // physical headers it will visit, including GNU and PAX metadata, to
    // reject excess file bytes before that allocation. Only the reader
    // interprets names and extended attributes or delivers entries.
    static func checkNext(at offset: Int, length end: Int, budget: ArchiveDirectory,
                          read: (Int) throws -> Data) throws {
        var cursor = offset
        while cursor < end {
            let header = try read(cursor)
            guard header.count == length else { throw ArchiveDirectory.Failure.invalid }
            if header.allSatisfy({ $0 == 0 }) { return }
            guard let size = bodySize(header), validChecksum(header), size <= end - cursor - length
            else { throw ArchiveDirectory.Failure.invalid }
            guard budget.remainingEntries > 0 else { throw ArchiveDirectory.Failure.limit }
            switch header[header.startIndex + 156] {
            case 0, 48, 55: // Regular and contiguous files.
                guard size <= budget.remainingBytes else { throw ArchiveDirectory.Failure.limit }
                return
            case 75, 76, 88, 103, 120: // K, L, X, g, x.
                cursor += length + (size + length - 1) / length * length
            default:
                return
            }
        }
    }

    private static func bodySize(_ header: Data) -> Int? {
        let field = header.dropFirst(124).prefix(12)
        guard field.first == 0x80 else { return octal(field) }
        // Positive base-256 field used by GNU tar.
        var size = 0
        for byte in field.dropFirst() {
            guard size <= Int.max >> 8 else { return nil }
            size = (size << 8) | Int(byte)
        }
        return size
    }

    private static func validChecksum(_ header: Data) -> Bool {
        guard let expected = octal(header.dropFirst(148).prefix(8)) else { return false }
        var unsigned = 0
        var signed = 0
        for (index, byte) in header.enumerated() {
            // Checksum bytes are spaces for the sum. Some older writers
            // treated non-ASCII filename bytes as signed.
            let value: UInt8 = (148..<156).contains(index) ? 32 : byte
            unsigned += Int(value)
            signed += Int(Int8(bitPattern: value))
        }
        return expected == unsigned || expected == signed
    }

    private static func octal(_ bytes: Data) -> Int? {
        let field = bytes.drop { $0 == 0 || $0 == 32 }
        let digits = field.prefix { (48...55).contains($0) }
        guard !digits.isEmpty, field.dropFirst(digits.count).allSatisfy({ $0 == 0 || $0 == 32 })
        else { return nil }
        return digits.reduce(0) { ($0 << 3) + Int($1 - 48) }
    }
}
