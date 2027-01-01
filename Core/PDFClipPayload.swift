import Foundation
#if canImport(Compression)
import Compression
#endif

/// Decode only a bounded, standalone page content stream from a verified
/// plain PDF. No external files, predictor parameters or preset dictionaries.
enum PDFClipPayload {
    static let limit = 2 * 1024 * 1024

    static func decode(_ bytes: Data, flate: Bool) throws -> Data? {
        try Task.checkCancellation()
        guard (1...limit).contains(bytes.count) else { return nil }
        if !flate { return bytes }
        #if canImport(Compression)
        guard bytes.count > 6 else { return nil }
        let start = bytes.startIndex
        let cmf = bytes[start], flags = bytes[start + 1]
        guard cmf & 15 == 8, cmf >> 4 <= 7, flags & 32 == 0,
              (Int(cmf) * 256 + Int(flags)).isMultiple(of: 31) else { return nil }
        let expected = bytes.suffix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        // COMPRESSION_ZLIB takes the DEFLATE payload without its RFC 1950
        // envelope. One spare byte distinguishes a full buffer from overflow.
        var output = Data(count: limit + 1)
        let count = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            bytes.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let first = src.bindMemory(to: UInt8.self).baseAddress,
                      let target = dst.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(target, dst.count, first + 2, src.count - 6, nil, COMPRESSION_ZLIB)
            }
        }
        guard (1...limit).contains(count) else { return nil }
        output.count = count
        guard try checksum(output) == expected else { return nil }
        return output
        #else
        return nil
        #endif
    }

    // Adler-32 as stored in the four-byte zlib trailer.
    static func checksum(_ decoded: Data) throws -> UInt32 {
        var low: UInt32 = 1, high: UInt32 = 0
        for (i, byte) in decoded.enumerated() {
            if i.isMultiple(of: 16_384) { try Task.checkCancellation() }
            low = (low + UInt32(byte)) % 65_521
            high = (high + low) % 65_521
        }
        return (high << 16) | low
    }
}
