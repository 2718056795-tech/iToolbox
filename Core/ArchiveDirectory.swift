import Foundation

/// ZIPFoundation's iterator can end early on an unreadable or encrypted
/// entry. Check the single-disk directory independently so a valid prefix
/// can never be published as a successful extraction.
struct ArchiveDirectory {
    enum Failure: Error { case invalid, limit, encryptedZIP, splitZIP }

    static let entryLimit = 1_000
    static let byteLimit = 512 * 1024 * 1024
    private(set) var remainingEntries = entryLimit
    private(set) var remainingBytes = byteLimit

    struct Member {
        let size: Int
        let compressed: Int
        let checksum: UInt32
    }

    mutating func reserve(entries: Int, bytes: Int) throws {
        guard entries >= 0, bytes >= 0,
              entries <= remainingEntries, bytes <= remainingBytes else {
            throw Failure.limit
        }
        remainingEntries -= entries
        remainingBytes -= bytes
    }

    /// Read bounded headers only. ZIPFoundation handles names, DEFLATE and
    /// streaming CRC computation. Budgets cover every archive in the batch.
    mutating func inspect(_ url: URL, check: () throws -> Void) throws -> [Member] {
        try check()
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let length = Int(exactly: try file.seekToEnd()), length >= 22 else { throw Failure.invalid }
        func read(_ position: Int, _ size: Int) throws -> Data {
            guard position >= 0, size >= 0, position <= length - size else { throw Failure.invalid }
            try file.seek(toOffset: UInt64(position))
            guard let data = try file.read(upToCount: size), data.count == size else { throw Failure.invalid }
            return data
        }

        // The last record has a 22-byte header and a 16-bit comment length.
        let start = max(0, length - 65_557)
        let tail = try read(start, length - start)
        guard let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: {
            tail.zip32($0) == 0x06054b50 && $0 + 22 + tail.zip16($0 + 20) == tail.count
        }) else {
            // A first split volume can have a spanning marker but no end record.
            if try read(0, 8).starts(with: [0x50, 0x4b, 7, 8, 0x50, 0x4b, 3, 4]) { throw Failure.splitZIP }
            throw Failure.invalid
        }
        guard tail.zip32(end + 4) == 0 else { throw Failure.splitZIP }
        guard tail.zip16(end + 8) == tail.zip16(end + 10) else { throw Failure.invalid }
        var count = tail.zip16(end + 10)
        var size = tail.zip32(end + 12)
        var directory = tail.zip32(end + 16)
        var limit = start + end
        if directory + size != limit {
            // ZIP64 writers can emit the extended records even for small archives.
            let locator = try read(limit - 20, 20)
            guard locator.zip32(0) == 0x07064b50, locator.zip32(16) > 0 else { throw Failure.invalid }
            guard locator.zip32(4) == 0, locator.zip32(16) == 1 else { throw Failure.splitZIP }
            let position = try locator.zip64(8)
            let header = try read(position, 56)
            guard header.zip32(0) == 0x06064b50, try header.zip64(4) == limit - 32 - position
            else { throw Failure.invalid }
            guard header.zip32(16) == 0, header.zip32(20) == 0 else { throw Failure.splitZIP }
            guard try header.zip64(24) == header.zip64(32) else { throw Failure.invalid }
            count = try header.zip64(32)
            size = try header.zip64(40)
            directory = try header.zip64(48)
            limit = position
        }
        guard count > 0, directory <= limit, size == limit - directory else { throw Failure.invalid }
        guard count <= remainingEntries else { throw Failure.limit }
        var members = [Member]()
        var intervals = [Range<Int>]()
        var cursor = directory
        var bytes = 0
        for _ in 0..<count {
            try check()
            let header = try read(cursor, 46)
            let flags = header.zip16(8), method = header.zip16(10)
            let nameSize = header.zip16(28), extraSize = header.zip16(30)
            let next = cursor + 46 + nameSize + extraSize + header.zip16(32)
            let mode = header.zip16(40) & 0xf000
            guard header.zip32(0) == 0x02014b50, next <= limit, (1...1_024).contains(nameSize),
                  mode == 0 || mode == 0x4000 || mode == 0x8000 else { throw Failure.invalid }
            guard header.zip16(34) == 0 else { throw Failure.splitZIP }
            guard flags & 0x2041 == 0 else { throw Failure.encryptedZIP }
            guard method == 0 || method == 8 else { throw Failure.invalid }
            let name = try read(cursor + 46, nameSize)
            var lengths = [header.zip32(24), header.zip32(20), header.zip32(42)]
            if lengths.contains(Int(UInt32.max)) {
                let extra = try read(cursor + 46 + nameSize, extraSize)
                try extra.expandZIP64(&lengths)
            }
            let member = Member(size: lengths[0], compressed: lengths[1], checksum: UInt32(header.zip32(16)))
            guard member.size <= remainingBytes - bytes else { throw Failure.limit }
            let offset = lengths[2]
            let local = try read(offset, 30)
            let data = offset + 30 + nameSize + local.zip16(28)
            // A legacy code page can display control bytes as printable symbols.
            guard !name.contains(where: { $0 < 32 || $0 == 127 }),
                  local.zip32(0) == 0x04034b50, local.zip16(6) == flags,
                  local.zip16(8) == method, local.zip16(26) == nameSize,
                  try read(offset + 30, nameSize) == name, member.compressed <= directory - data,
                  method != 0 || member.compressed == member.size else { throw Failure.invalid }

            var upper = data + member.compressed
            if flags & 8 == 0 {
                var localSizes = [local.zip32(22), local.zip32(18)]
                if localSizes.contains(Int(UInt32.max)) {
                    try read(offset + 30 + nameSize, local.zip16(28)).expandZIP64(&localSizes)
                }
                guard localSizes == [member.size, member.compressed], local.zip32(14) == Int(member.checksum)
                else { throw Failure.invalid }
            } else {
                // Streaming writers put CRC and sizes after the payload.
                let descriptor = try read(upper, min(24, directory - upper))
                upper += try descriptor.descriptorLength(for: member)
            }
            intervals.append(offset..<upper)
            members.append(member)
            bytes += member.size
            cursor = next
        }
        guard cursor == limit else { throw Failure.invalid }
        var previous = 0
        for range in intervals.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            guard range.lowerBound >= previous else { throw Failure.invalid }
            previous = range.upperBound
        }
        try check()
        try reserve(entries: count, bytes: bytes)
        return members
    }
}

private extension Data {
    // All fixed-length headers have been read in full before decoding.
    func zip16(_ p: Int) -> Int { Int(self[p]) | Int(self[p + 1]) << 8 }
    func zip32(_ p: Int) -> Int { zip16(p) | zip16(p + 2) << 16 }
    func zip64(_ p: Int) throws -> Int {
        guard zip32(p + 4) <= Int.max >> 32 else { throw ArchiveDirectory.Failure.invalid }
        return zip32(p) | zip32(p + 4) << 32
    }

    func expandZIP64(_ fields: inout [Int]) throws {
        var index = 0
        while index + 4 <= count {
            let type = zip16(index), end = index + 4 + zip16(index + 2)
            guard end <= count else { throw ArchiveDirectory.Failure.invalid }
            if type == 1 {
                index += 4
                for i in fields.indices where fields[i] == Int(UInt32.max) {
                    guard index + 8 <= end else { throw ArchiveDirectory.Failure.invalid }
                    fields[i] = try zip64(index)
                    index += 8
                }
                return
            }
            index = end
        }
        throw ArchiveDirectory.Failure.invalid
    }

    func descriptorLength(for member: ArchiveDirectory.Member) throws -> Int {
        guard count >= 12 else { throw ArchiveDirectory.Failure.invalid }
        let offset = zip32(0) == 0x08074b50 && count >= 16 && zip32(4) == Int(member.checksum) ? 4 : 0
        guard zip32(offset) == Int(member.checksum) else { throw ArchiveDirectory.Failure.invalid }
        if zip32(offset + 4) == member.compressed, zip32(offset + 8) == member.size { return offset + 12 }
        if count >= offset + 20, try zip64(offset + 4) == member.compressed,
           try zip64(offset + 12) == member.size { return offset + 20 }
        throw ArchiveDirectory.Failure.invalid
    }
}
