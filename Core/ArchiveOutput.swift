import Foundation

/// A single non-ZIP file. The caller owns the staging file and closes it
/// before publishing the member. ZIPFoundation already streams its own CRC.
final class ArchiveOutput {
    static let chunkSize = 64 * 1024
    private let size: Int
    private var remaining: Int
    private var crc = UInt32.max
    private let check: () throws -> Void
    private let write: (Data) throws -> Void

    init(size: Int, check: @escaping () throws -> Void, write: @escaping (Data) throws -> Void) throws {
        // The archive tree reserves size zero for directories.
        guard size > 0 else { throw ArchiveDirectory.Failure.invalid }
        guard size <= ArchiveDirectory.byteLimit else { throw ArchiveDirectory.Failure.limit }
        self.size = size
        remaining = size
        self.check = check
        self.write = write
    }

    func append(_ data: Data) throws {
        guard data.count <= remaining else { throw ArchiveDirectory.Failure.invalid }
        var start = data.startIndex
        while start < data.endIndex {
            try check()
            let end = start + min(Self.chunkSize, data.endIndex - start)
            let chunk = data[start..<end]
            try write(chunk)
            remaining -= chunk.count
            var value = crc
            chunk.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                for byte in bytes {
                    value = Self.crcTable[Int((value ^ UInt32(byte)) & 0xFF)] ^ (value >> 8)
                }
            }
            crc = value
            start = end
        }
    }

    func finish() throws -> ArchiveDirectory.Member {
        try check()
        guard remaining == 0 else { throw ArchiveDirectory.Failure.invalid }
        return ArchiveDirectory.Member(size: size, compressed: size, checksum: crc ^ UInt32.max)
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }
}
