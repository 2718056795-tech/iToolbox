import Foundation

/// A single-disk, stored ZIP. Only the fixed ASCII package part names
/// reach this writer. No user text is used for archive paths.
struct OfficeArchive {
    private struct SizeLimit: LocalizedError {
        var errorDescription: String? { "Office 文件过大，请减少页数后分批导出。" }
    }
    let file: FileHandle
    var central = Data()
    var count: UInt16 = 0
    var offset: UInt32 = 0

    static let crcTable: [UInt32] = (0..<256).map {
        var entry = UInt32($0)
        for _ in 0..<8 { entry = (entry >> 1) ^ (entry & 1 == 0 ? 0 : 0xedb88320) }
        return entry
    }

    mutating func add(_ name: String, _ xml: String) throws {
        try add(name, Data(xml.utf8))
    }

    mutating func add(_ name: String, _ body: Data) throws {
        let path = Data(name.utf8)
        guard count < 4096, path.count < 256 else { throw SizeLimit() }
        guard Int(offset) + body.count + path.count + 30 <= 256 * 1024 * 1024 else { throw SizeLimit() }
        var crc = UInt32.max
        for (index, byte) in body.enumerated() {
            if index % 16_384 == 0 { try Task.checkCancellation() }
            crc = (crc >> 8) ^ Self.crcTable[Int((crc ^ UInt32(byte)) & 0xff)]
        }
        let size = UInt32(body.count)
        var common = Data()
        common.words(20, 0, 0, 0, 33) // version, flags, method, DOS time, 1980-01-01
        common.dwords(~crc, size, size)
        common.words(UInt16(path.count), 0)
        var header = Data()
        header.dwords(0x04034b50)
        header.append(common)
        header.append(path)
        try file.write(contentsOf: header)
        try file.write(contentsOf: body)
        central.dwords(0x02014b50)
        central.words(20)
        central.append(common)
        central.words(0, 0, 0)
        central.dwords(0, offset)
        central.append(path)
        count += 1
        offset += UInt32(header.count) + size
    }

    func finish() throws {
        var trailer = Data()
        trailer.dwords(0x06054b50)
        trailer.words(0, 0, count, count)
        trailer.dwords(UInt32(central.count), offset)
        trailer.words(0)
        try file.write(contentsOf: central)
        try file.write(contentsOf: trailer)
    }
}

private extension Data {
    mutating func words(_ values: UInt16...) {
        for value in values {
            append(UInt8(truncatingIfNeeded: value))
            append(UInt8(value >> 8))
        }
    }

    mutating func dwords(_ values: UInt32...) {
        for value in values { words(UInt16(truncatingIfNeeded: value), UInt16(value >> 16)) }
    }
}
