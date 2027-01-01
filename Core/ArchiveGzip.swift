#if canImport(zlib)
import Foundation
import zlib

/// A concatenated GZ is one logical file. The system decoder validates
/// CRC32 and ISIZE on each member, including members after an empty one.
enum ArchiveGzip {
    struct Result {
        let fileName: String?
        let isTar: Bool
        let size: Int
        let checksum: UInt32
    }

    static func decode(size: Int, tarHint: Bool, remainingBytes: Int, check: () throws -> Void,
                       read: (Int) throws -> Data, write: (Data) throws -> Void) throws -> Result {
        try check()
        guard size >= 20 else { throw ArchiveDirectory.Failure.invalid }
        guard size <= ArchiveDirectory.byteLimit, remainingBytes >= 0 else { throw ArchiveDirectory.Failure.limit }
        var total = 0
        var checksum: UInt = 0
        var isTar = tarHint
        var stream = z_stream()
        // Keep the z_stream and first header addresses stable until inflate
        // has finished using them. A truncated name is never used for output.
        let fileName = try withUnsafeMutablePointer(to: &stream) { state -> String? in
            guard inflateInit2_(state, MAX_WBITS + 16, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
            else { throw ArchiveDirectory.Failure.invalid }
            defer { inflateEnd(state) }
            var name = [UInt8](repeating: 0, count: DocumentFilename.limit + 1)
            return try name.withUnsafeMutableBufferPointer { bytes in
                var header = gz_header()
                header.name = bytes.baseAddress
                header.name_max = UInt32(bytes.count)
                try withUnsafeMutablePointer(to: &header) { head in
                    guard inflateGetHeader(state, head) == Z_OK else { throw ArchiveDirectory.Failure.invalid }
                    try pump(state, size: size, check: check, read: read) { chunk in
                        // The first flush spans members and holds at most one
                        // TAR block. TAR headers/padding aren't file bytes.
                        if total == 0, !isTar { isTar = ArchiveTarHeader.matches(chunk) }
                        let limit = isTar ? ArchiveDirectory.byteLimit : min(remainingBytes, ArchiveDirectory.byteLimit)
                        guard chunk.count <= limit - total else { throw ArchiveDirectory.Failure.limit }
                        if !isTar {
                            checksum = chunk.withUnsafeBytes { buffer in
                                crc32(checksum, buffer.bindMemory(to: UInt8.self).baseAddress, UInt32(buffer.count))
                            }
                        }
                        try write(chunk)
                        total += chunk.count
                        // Leave one byte to distinguish a complete stream
                        // at the limit from an overrun in the next member.
                        return min(ArchiveOutput.chunkSize, limit - total + 1)
                    }
                }
                guard header.name != nil, let end = bytes.firstIndex(of: 0), end > 0 else { return nil }
                return String(bytes: bytes[..<end], encoding: .isoLatin1)
            }
        }
        try check()
        return Result(fileName: fileName, isTar: isTar, size: total, checksum: UInt32(checksum))
    }

    private static func pump(_ state: UnsafeMutablePointer<z_stream>, size: Int, check: () throws -> Void,
                             read: (Int) throws -> Data, emit: (Data) throws -> Int) throws {
        var remaining = size
        var ended = false
        var output = Data(count: ArchiveOutput.chunkSize)
        var capacity = ArchiveTarHeader.length
        var filled = 0
        while remaining > 0 {
            try check()
            let requested = min(remaining, ArchiveOutput.chunkSize)
            let input = try read(requested)
            guard !input.isEmpty, input.count <= requested else { throw ArchiveDirectory.Failure.invalid }
            remaining -= input.count
            try input.withUnsafeBytes { source in
                state.pointee.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: UInt8.self).baseAddress)
                state.pointee.avail_in = UInt32(source.count)
                defer { state.pointee.next_in = nil }
                while state.pointee.avail_in > 0 {
                    try check()
                    if ended {
                        // Keep unconsumed input when the next member starts
                        // in the same read. Never ignore a damaged tail.
                        guard inflateReset(state) == Z_OK else { throw ArchiveDirectory.Failure.invalid }
                        ended = false
                    }
                    let before = state.pointee.avail_in
                    let status = output.withUnsafeMutableBytes { destination -> Int32 in
                        state.pointee.next_out = destination.bindMemory(to: UInt8.self).baseAddress?.advanced(by: filled)
                        state.pointee.avail_out = UInt32(capacity - filled)
                        defer { state.pointee.next_out = nil }
                        return inflate(state, Z_NO_FLUSH)
                    }
                    let count = capacity - Int(state.pointee.avail_out)
                    guard status == Z_OK || status == Z_STREAM_END,
                          state.pointee.avail_in < before || count > filled else { throw ArchiveDirectory.Failure.invalid }
                    ended = status == Z_STREAM_END
                    filled = count
                    if filled == capacity {
                        capacity = try emit(output.prefix(filled))
                        filled = 0
                    }
                }
            }
        }
        guard ended else { throw ArchiveDirectory.Failure.invalid }
        if filled > 0 { _ = try emit(output.prefix(filled)) }
    }
}
#endif
