import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif

enum TransportStream {
    private static let packetSize = 188
    private static let nullPID = 0x1fff

    /// Check every complete packet supplied, whether a full segment or a 4 KiB probe ending mid-packet.
    static func valid(_ bytes: Data) -> Bool {
        bytes.withUnsafeBytes { buffer in
            let packets = buffer.count / packetSize
            guard packets >= 3 else { return false }
            var hasPayload = false
            for index in 0..<packets {
                guard let packet = Packet(buffer, at: index * packetSize) else { return false }
                if packet.pid != nullPID, packet.payload != nil { hasPayload = true }
            }
            return hasPayload
        }
    }

    /// Verify the assembled clear MPEG-TS has an advertised video PID with actual PES data.
    /// For a VOD playlist also check the PTS span: a packet-aligned prefix may contain real video.
    static func hasVideo(at url: URL, minimumDuration: Double = 0) throws -> Bool {
        try Task.checkCancellation()
        guard url.isFileURL else { return false }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let length = try input.seekToEnd()
        guard length >= UInt64(3 * packetSize), length <= 512_000_000,
              length.isMultiple(of: UInt64(packetSize)) else { return false }
        try input.seek(toOffset: 0)

        var scan = VideoScan()
        var remaining = Int(length)
        while remaining > 0 {
            try Task.checkCancellation()
            let count = min(remaining, packetSize * 512)
            guard let chunk = try input.read(upToCount: count), chunk.count == count else { return false }
            let intact = chunk.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                for offset in stride(from: 0, to: count, by: packetSize) {
                    guard let packet = Packet(buffer, at: offset) else { return false }
                    scan.read(packet, from: buffer)
                }
                return true
            }
            guard intact else { return false }
            remaining -= count
        }
        guard try input.read(upToCount: 1)?.isEmpty != false else { return false }
        try Task.checkCancellation()
        return scan.hasVideo(minimumDuration: minimumDuration)
    }

    private struct Packet {
        let pid: Int
        let continuity: Int
        let startsPayload: Bool
        let discontinuity: Bool
        let payload: Range<Int>?

        init?(_ bytes: UnsafeRawBufferPointer, at offset: Int) {
            let flags = bytes[offset + 3]
            guard bytes[offset] == 0x47, bytes[offset + 1] & 0x80 == 0, flags & 0xc0 == 0 else { return nil }
            let start = offset + 4
            let end = offset + packetSize
            switch flags & 0x30 {
            case 0x10:
                discontinuity = false
                payload = start..<end
            case 0x20:
                guard bytes[start] == 183 else { return nil }
                discontinuity = bytes[start + 1] & 0x80 != 0
                payload = nil
            case 0x30:
                let length = Int(bytes[start])
                guard length <= 182 else { return nil }
                discontinuity = length > 0 && bytes[start + 1] & 0x80 != 0
                payload = (start + 1 + length)..<end
            default:
                return nil
            }
            pid = Int(bytes[offset + 1] & 0x1f) << 8 | Int(bytes[offset + 2])
            continuity = Int(flags & 0x0f)
            startsPayload = bytes[offset + 1] & 0x40 != 0
        }
    }

    private struct Program: Hashable {
        let number: Int
        let mapPID: Int
    }

    // Program association and map tables use the ISO/IEC 13818-1 section
    // syntax. A section may span packets, and one packet may start several.
    private struct Sections {
        private var pending: [UInt8] = []
        private var lastContinuity: Int?

        mutating func read(_ packet: Packet, from bytes: UnsafeRawBufferPointer) -> [[UInt8]] {
            if packet.discontinuity {
                pending.removeAll(keepingCapacity: true)
                lastContinuity = nil
            }
            guard let payload = packet.payload else { return [] }
            if packet.continuity == lastContinuity { return [] }
            if let lastContinuity, packet.continuity != ((lastContinuity + 1) & 0x0f) {
                pending.removeAll(keepingCapacity: true)
            }
            lastContinuity = packet.continuity

            var completed: [[UInt8]] = []
            if packet.startsPayload {
                let first = payload.lowerBound + 1
                let next = first + Int(bytes[payload.lowerBound])
                guard next < payload.upperBound else {
                    pending.removeAll(keepingCapacity: true)
                    return []
                }
                if !pending.isEmpty {
                    collect(bytes, range: first..<next, mayStart: false, into: &completed)
                    pending.removeAll(keepingCapacity: true)
                }
                collect(bytes, range: next..<payload.upperBound, mayStart: true, into: &completed)
            } else if !pending.isEmpty {
                collect(bytes, range: payload, mayStart: false, into: &completed)
            }
            return completed
        }

        private mutating func collect(_ bytes: UnsafeRawBufferPointer, range: Range<Int>,
                                      mayStart: Bool, into completed: inout [[UInt8]]) {
            var cursor = range.lowerBound
            while cursor < range.upperBound {
                if pending.isEmpty, !mayStart || bytes[cursor] == 0xff { return }
                if pending.count < 3 {
                    let count = min(3 - pending.count, range.upperBound - cursor)
                    pending.append(contentsOf: bytes[cursor..<(cursor + count)])
                    cursor += count
                    if pending.count < 3 { return }
                }
                let sectionLength = (Int(pending[1] & 0x0f) << 8) | Int(pending[2])
                guard pending[1] & 0xf0 == 0xb0, (9...1021).contains(sectionLength) else {
                    pending.removeAll(keepingCapacity: true)
                    return
                }
                let length = sectionLength + 3
                let count = min(length - pending.count, range.upperBound - cursor)
                pending.append(contentsOf: bytes[cursor..<(cursor + count)])
                cursor += count
                guard pending.count == length else { return }
                completed.append(pending)
                pending.removeAll(keepingCapacity: true)
            }
        }
    }

    private struct VideoPES {
        private var prefix: [UInt8] = []
        private var received = 0
        private var length: Int?
        private var continuity: Int?
        private var lastWasStart = false
        private var capturedTimestamps = false
        private var firstPTS: Int?
        private var earliest = 0
        private var latest = 0
        private var timestampCount = 0
        private var reorderedPresentation = false
        private var firstDTS: Int?
        private var lastDTS: Int?
        private var decodeStep: Int?
        private var regularDecodeClock = true
        private var hasExplicitDTS = false
        private(set) var found = false
        private(set) var broken = false

        var incomplete: Bool { length.map { received < $0 } ?? false }

        var seconds: Double {
            guard timestampCount > 1 else { return 0 }
            let span = Double(latest - earliest) / 90_000
            // The final frame has a presentation time but no following frame.
            let presentation = span + span / Double(timestampCount - 1)
            // A reference frame can arrive before later B frames with earlier PTS.
            // Use the decode clock as a second bound when its cadence is known.
            guard reorderedPresentation, hasExplicitDTS, regularDecodeClock, timestampCount >= 4,
                  let firstDTS, let lastDTS, let decodeStep else { return presentation }
            let decode = Double(timestampDelta(lastDTS, from: firstDTS) + decodeStep) / 90_000
            return min(presentation, decode)
        }

        private func timestampDelta(_ ticks: Int, from origin: Int) -> Int {
            let half = 1 << 32
            return ((ticks - origin + half) & (2 * half - 1)) - half
        }

        // ISO/IEC 13818-1 PES timestamp fields and prefixes.
        private func timestamp(at offset: Int, prefix marker: UInt8) -> Int? {
            guard prefix[offset] >> 4 == marker, prefix[offset] & 1 == 1,
                  prefix[offset + 2] & 1 == 1, prefix[offset + 4] & 1 == 1 else { return nil }
            let upper = Int((prefix[offset] >> 1) & 7) << 30
            let middle = (Int(prefix[offset + 1]) << 7 | Int(prefix[offset + 2] >> 1)) << 15
            return upper | middle | (Int(prefix[offset + 3]) << 7) | Int(prefix[offset + 4] >> 1)
        }

        private mutating func recordTimestamps() {
            guard !capturedTimestamps else { return }
            capturedTimestamps = true
            let includesDTS = prefix[7] & 0xc0 == 0xc0
            guard prefix[7] & 0x80 != 0, prefix[8] >= 5,
                  let presentation = timestamp(at: 9, prefix: includesDTS ? 3 : 2) else {
                regularDecodeClock = false
                return
            }
            let origin = firstPTS ?? presentation
            firstPTS = origin
            let delta = timestampDelta(presentation, from: origin)
            reorderedPresentation = reorderedPresentation || delta < latest
            earliest = min(earliest, delta)
            latest = max(latest, delta)
            timestampCount += 1

            // A PES with PTS alone uses the same timestamp for decode and presentation.
            // Missing timestamps and variable decode cadence leave the PTS estimate in use.
            let decode = includesDTS ? (prefix[8] >= 10 ? timestamp(at: 14, prefix: 1) : nil) : presentation
            guard regularDecodeClock, let decode else {
                regularDecodeClock = false
                return
            }
            hasExplicitDTS = hasExplicitDTS || includesDTS
            if let lastDTS {
                let step = timestampDelta(decode, from: lastDTS)
                let reference = decodeStep ?? step
                guard step > 0, abs(step - reference) <= max(1, reference / 100) else {
                    regularDecodeClock = false
                    return
                }
                decodeStep = reference
            } else {
                firstDTS = decode
            }
            lastDTS = decode
        }

        mutating func read(_ packet: Packet, from bytes: UnsafeRawBufferPointer) {
            if packet.discontinuity {
                continuity = nil
                regularDecodeClock = false
            }
            guard let payload = packet.payload else { return }
            if packet.startsPayload {
                if lastWasStart, packet.continuity == continuity, payload.count == received,
                   bytes[payload].elementsEqual(prefix) { return }
                if incomplete { broken = true }
                capturedTimestamps = false
                prefix.removeAll(keepingCapacity: true)
                received = 0
                length = nil
            } else {
                guard received > 0 else { return }
                if let continuity {
                    if packet.continuity == continuity { return } // Legal duplicate transport packets.
                    if packet.continuity != ((continuity + 1) & 0x0f) { broken = true }
                }
            }
            continuity = packet.continuity
            lastWasStart = packet.startsPayload
            received += payload.count
            guard prefix.count < 265 else { return }
            prefix.append(contentsOf: bytes[payload.prefix(265 - prefix.count)])
            guard prefix.count >= 9 else { return }
            let streamID = prefix[3]
            guard prefix[0] == 0, prefix[1] == 0, prefix[2] == 1,
                  (0xe0...0xef).contains(streamID) || streamID == 0xbd || streamID == 0xfd,
                  prefix[6] & 0xc0 == 0x80 else {
                received = 0
                return
            }
            let packetLength = (Int(prefix[4]) << 8) | Int(prefix[5])
            let headerLength = 9 + Int(prefix[8])
            if packetLength != 0 {
                guard packetLength + 6 > headerLength else {
                    broken = true
                    return
                }
                length = packetLength + 6
            }
            if prefix.count > headerLength {
                found = true
                recordTimestamps()
            }
        }
    }

    private struct VideoScan {
        // Bound the history of changing program maps even for a malformed file
        // that announces new programs or streams in every packet.
        private static let maximumPrograms = 8192
        private static let maximumVideoMappings = 65_536
        private var tables: [Int: Sections] = [0: Sections()]
        private var programs: Set<Program> = []
        private var video: [Program: Set<Int>] = [:]
        private var streams: [Int: VideoPES] = [:]
        private var videoMappings = 0
        private var exceededTablesLimit = false

        func hasVideo(minimumDuration: Double) -> Bool {
            guard !exceededTablesLimit else { return false }
            var pids: Set<Int> = []
            for program in programs {
                if let advertised = video[program] { pids.formUnion(advertised) }
            }
            return pids.contains { pid in
                guard let stream = streams[pid], stream.found else { return false }
                return stream.seconds >= minimumDuration
            }
                && pids.allSatisfy { pid in streams[pid].map { !$0.broken && !$0.incomplete } ?? true }
        }

        mutating func read(_ packet: Packet, from bytes: UnsafeRawBufferPointer) {
            let pid = packet.pid
            guard pid != nullPID, !exceededTablesLimit else { return }
            if tables[pid] != nil || startsProgramMap(packet, from: bytes) {
                for section in tables[pid, default: Sections()].read(packet, from: bytes) {
                    if pid == 0 { readAssociation(section) }
                    else { readMap(section, pid: pid) }
                }
            } else if streams[pid] != nil || packet.startsPayload {
                streams[pid, default: VideoPES()].read(packet, from: bytes)
            }
        }

        private func startsProgramMap(_ packet: Packet, from bytes: UnsafeRawBufferPointer) -> Bool {
            guard packet.startsPayload, let payload = packet.payload else { return false }
            let start = payload.lowerBound + 1 + Int(bytes[payload.lowerBound])
            return start + 2 < payload.upperBound && bytes[start] == 0x02 && bytes[start + 1] & 0xf0 == 0xb0
        }

        private mutating func readAssociation(_ section: [UInt8]) {
            let end = section.count - 4
            guard section[0] == 0, (end - 8).isMultiple(of: 4), validSection(section) else { return }
            for offset in stride(from: 8, to: end, by: 4) {
                let number = word(section, at: offset)
                let pid = word(section, at: offset + 2) & 0x1fff
                if number > 0, (0x10..<nullPID).contains(pid) {
                    programs.insert(Program(number: number, mapPID: pid))
                    if programs.count > Self.maximumPrograms {
                        exceededTablesLimit = true
                        return
                    }
                    if tables[pid] == nil { tables[pid] = Sections() }
                }
            }
        }

        private mutating func readMap(_ section: [UInt8], pid: Int) {
            guard section.count >= 16, section[0] == 2, validSection(section) else { return }
            let program = Program(number: word(section, at: 3), mapPID: pid)
            let end = section.count - 4
            var offset = 12 + (word(section, at: 10) & 0x0fff)
            var pids: Set<Int> = []
            while offset + 5 <= end {
                let kind = section[offset]
                let elementaryPID = word(section, at: offset + 1) & 0x1fff
                offset += 5 + (word(section, at: offset + 3) & 0x0fff)
                if Self.videoTypes.contains(kind), (0x10..<nullPID).contains(elementaryPID) {
                    pids.insert(elementaryPID)
                }
            }
            guard offset == end, !pids.isEmpty else { return }
            let old = video[program]?.count ?? 0
            video[program, default: []].formUnion(pids)
            videoMappings += (video[program]?.count ?? 0) - old
            exceededTablesLimit = video.count > Self.maximumPrograms || videoMappings > Self.maximumVideoMappings
        }

        // MPEG Systems stream type assignments and FFmpeg's MPEG-TS video types.
        private static let videoTypes: Set<UInt8> = [
            0x01, 0x02, 0x10, 0x1b, 0x1e, 0x1f, 0x20, 0x21, 0x22, 0x23, 0x24, 0x25, 0x26,
            0x32, 0x33, 0x34, 0x42, 0xd1, 0xd2, 0xd4, 0xea
        ]

        private func word(_ section: [UInt8], at offset: Int) -> Int {
            (Int(section[offset]) << 8) | Int(section[offset + 1])
        }

        private func validSection(_ section: [UInt8]) -> Bool {
            guard section[5] & 0x01 != 0, section[6] <= section[7] else { return false }
            var checksum: UInt32 = 0xffff_ffff
            for byte in section {
                checksum ^= UInt32(byte) << 24
                for _ in 0..<8 {
                    checksum = (checksum << 1) ^ (checksum & 0x8000_0000 == 0 ? 0 : 0x04c1_1db7)
                }
            }
            return checksum == 0
        }
    }

    /// A false result leaves the original .ts available for Files. Only publish a verified MP4.
    static func export(_ source: URL, to mp4: URL, minimumVideoDuration: Double = 0) async throws -> Bool {
        try Task.checkCancellation()
        #if canImport(AVFoundation)
        let files = FileManager.default
        guard source.isFileURL, mp4.isFileURL, !files.fileExists(atPath: mp4.path) else { return false }
        let staging = mp4.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? files.removeItem(at: staging) }
        do {
            let complete = try await remux(source, to: staging, minimumVideoDuration: minimumVideoDuration)
            try Task.checkCancellation()
            guard complete else { return false }
            try files.moveItem(at: staging, to: mp4)
            return true
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return false
        }
        #else
        return false
        #endif
    }

    #if canImport(AVFoundation)
    private static func remux(_ source: URL, to staging: URL, minimumVideoDuration: Double) async throws -> Bool {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard let sample = try input.read(upToCount: 4096), valid(sample),
              try input.seekToEnd() % UInt64(packetSize) == 0 else { return false }
        let options = [AVURLAssetPreferPreciseDurationAndTimingKey: true]
        let asset = AVURLAsset(url: source, options: options)
        guard let original = try await inspect(asset),
              let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
              session.supportedFileTypes.contains(.mp4) else { return false }
        try Task.checkCancellation()
        if #available(iOS 18, macOS 15, *) {
            try await session.export(to: staging, as: .mp4)
        } else {
            session.outputURL = staging
            session.outputFileType = .mp4
            let cancellation = LegacyCancellation(session: session)
            await withTaskCancellationHandler {
                await session.export()
            } onCancel: {
                cancellation.request()
            }
            try Task.checkCancellation()
            guard session.status == .completed else { return false }
        }
        let result = AVURLAsset(url: staging, options: options)
        guard let output = try await inspect(result), try await result.load(.isPlayable),
              output.audioCount == original.audioCount,
              abs(output.seconds - original.seconds) <= min(0.25, original.seconds * 0.02)
        else { return false }
        // The container duration can include an audio tail. Check the actual
        // movie track and never replace an intact source with a shorter export.
        guard let track = try await result.loadTracks(withMediaType: .video).first else { return false }
        let seconds = try await track.load(.timeRange).duration.seconds
        return seconds.isFinite && seconds > 0 && seconds >= minimumVideoDuration
    }

    private static func inspect(_ asset: AVAsset) async throws -> (seconds: Double, audioCount: Int)? {
        let seconds = try await asset.load(.duration).seconds
        let video = try await asset.loadTracks(withMediaType: .video)
        guard seconds.isFinite, seconds > 0, !video.isEmpty else { return nil }
        let audio = try await asset.loadTracks(withMediaType: .audio)
        return (seconds, audio.count)
    }

    // Only the iOS 17 / macOS 13–14 cancellation request crosses task boundaries.
    private struct LegacyCancellation: @unchecked Sendable {
        let session: AVAssetExportSession
        func request() { session.cancelExport() }
    }
    #endif
}
