import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sniff bytes rather than trusting a URL suffix, a server-supplied filename or a login page's MIME type.
struct MediaFormat: Hashable, Sendable {
    let kind: MediaKind
    let ext: String
    static let probeLength = 4100
    static let maximumFileBytes = 512_000_000

    var requiresFileTransfer: Bool { Self.requiresFileTransfer(ext) }

    static func requiresFileTransfer(_ extensionName: String) -> Bool {
        ["avi", "mkv", "webm"].contains(extensionName.lowercased())
    }

    static func detect(_ header: Data) -> MediaFormat? {
        let b = Array(header.prefix(probeLength))
        guard b.count >= 12 else { return nil }
        if b.starts(with: [0xff, 0xd8, 0xff]) { return .init(kind: .image, ext: "jpg") }
        if b.starts(with: [137,80,78,71,13,10,26,10]) { return .init(kind: .image, ext: "png") }
        if b.starts(with: "GIF89a".utf8) || b.starts(with: "GIF87a".utf8) { return .init(kind: .image, ext: "gif") }
        // Media signatures adapted from file-type (MIT), 5c400da13d4c03aefa9604f6fccefbd1da6dc689.
        // source/index.js and source/detectors/ebml.js in sindresorhus/file-type.
        if b.starts(with: [0x42, 0x4d]), b.count >= 14 { return .init(kind: .image, ext: "bmp") }
        if b.starts(with: [0x49, 0x49, 0x2a, 0]) || b.starts(with: [0x4d, 0x4d, 0, 0x2a]) {
            return .init(kind: .image, ext: "tif")
        }
        if b.starts(with: "RIFF".utf8) {
            if b[8...].starts(with: "WEBP".utf8) { return .init(kind: .image, ext: "webp") }
            if b[8...].starts(with: "AVI ".utf8) { return .init(kind: .video, ext: "avi") }
        }
        if b.starts(with: [0x1a, 0x45, 0xdf, 0xa3]) {
            switch ebmlDocumentType(b) {
            case "webm": return .init(kind: .video, ext: "webm")
            case "matroska": return .init(kind: .video, ext: "mkv")
            default: return nil
            }
        }
        let leadingAtom = String(decoding: b[4..<8], as: UTF8.self)
        // QuickTime variants in file-type's source/index.js can omit the brand box.
        if ["free", "mdat", "moov", "wide"].contains(leadingAtom) {
            guard let atom = atomSize(b, remaining: maximumFileBytes, allowsToEnd: false),
                  !["mdat", "moov"].contains(leadingAtom) || atom.length > atom.header else { return nil }
            return .init(kind: .video, ext: "mov")
        }
        guard leadingAtom == "ftyp" else { return nil }
        let brand = String(decoding: b[8...11], as: UTF8.self)
            .replacingOccurrences(of: "\0", with: " ").trimmingCharacters(in: .whitespaces)
        switch brand {
        case "avif", "avis": return .init(kind: .image, ext: "avif")
        case "heic", "heix", "hevc", "hevx", "mif1", "msf1": return .init(kind: .image, ext: "heic")
        case "qt": return .init(kind: .video, ext: "mov")
        case "M4V", "M4VH", "M4VP": return .init(kind: .video, ext: "m4v")
        case "isom", "mp41", "mp42", "avc1", "iso2", "iso4", "iso5", "iso6", "hvc1", "dash", "MSNV":
            return .init(kind: .video, ext: "mp4")
        default:
            if brand.hasPrefix("3g2") { return .init(kind: .video, ext: "3g2") }
            if brand.hasPrefix("3g") { return .init(kind: .video, ext: "3gp") }
            return nil
        }
    }

    /// DocType is a child of the EBML header. Do not match strings in unrelated payloads.
    private static func ebmlDocumentType(_ bytes: [UInt8]) -> String? {
        var offset = 4
        guard let length = ebmlField(bytes, offset: &offset, unmask: true), length <= 16 * 1024 * 1024 else { return nil }
        let end = min(bytes.count, offset + length)
        while offset < end {
            guard let id = ebmlField(bytes, offset: &offset, unmask: false),
                  let length = ebmlField(bytes, offset: &offset, unmask: true),
                  offset <= end, length <= end - offset else { return nil }
            if id == 0x4282 {
                guard (1...64).contains(length) else { return nil }
                return String(decoding: bytes[offset..<(offset + length)].prefix { $0 != 0 }, as: UTF8.self)
            }
            offset += length
        }
        return nil
    }

    private static func ebmlField(_ bytes: [UInt8], offset: inout Int, unmask: Bool, allowUnknown: Bool = false, trackNumber: Bool = false) -> Int? {
        guard offset < bytes.count, bytes[offset] != 0 else { return nil }
        let first = bytes[offset]
        let width = first.leadingZeroBitCount + 1
        guard width <= (unmask ? 8 : 4), width <= bytes.count - offset else { return nil }
        let marker = UInt8(0x80 >> (width - 1))
        var value = Int(unmask ? first ^ marker : first)
        for byte in bytes[(offset + 1)..<(offset + width)] { value = (value << 8) | Int(byte) }
        offset += width
        if unmask, !trackNumber, value == (1 << (7 * width)) - 1 { return allowUnknown ? -1 : nil }
        return value
    }

    static func atomSize(_ bytes: [UInt8], remaining: Int, allowsToEnd: Bool) -> (length: Int, header: Int)? {
        guard bytes.count >= 8 else { return nil }
        let short = bytes[..<4].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        let length: UInt64
        let header = short == 1 ? 16 : 8
        if short == 1 {
            guard bytes.count >= 16 else { return nil }
            length = bytes[8..<16].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        } else if short == 0, allowsToEnd {
            length = UInt64(remaining)
        } else {
            length = short
        }
        guard length >= UInt64(header), length <= UInt64(remaining) else { return nil }
        return (Int(length), header)
    }

    /// Reject truncated containers before exporting files that require another player.
    /// This checks framing and media payload, independently of the installed codecs.
    func validatesVideoContainer(at url: URL) throws -> Bool {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        // Foundation may cache fileSizeKey on a URL even after a replacement or
        // truncation. Use the same open file for length, header and all seeks.
        let endOffset = try file.seekToEnd()
        guard (13...UInt64(Self.maximumFileBytes)).contains(endOffset) else { return false }
        let size = Int(endOffset)
        try file.seek(toOffset: 0)
        let bytes = Array(try file.read(upToCount: Self.probeLength) ?? Data())
        guard bytes.count == min(size, Self.probeLength), Self.detect(Data(bytes)) == self else { return false }
        switch ext {
        case "avi":
            var avi = AVIInspection(file: file)
            return try avi.hasVideo(size: size)
        case "webm", "mkv":
            var offset = 4
            guard let length = Self.ebmlField(bytes, offset: &offset, unmask: true),
                  length < bytes.count - offset else { return false }
            offset += length
            guard Self.ebmlField(bytes, offset: &offset, unmask: false) == 0x18538067,
                  let segmentLength = Self.ebmlField(bytes, offset: &offset, unmask: true, allowUnknown: true),
                  segmentLength <= size - offset else { return false }
            let end = segmentLength == -1 ? size : offset + segmentLength
            return try Self.hasEBMLVideo(file, segment: offset..<end)
        default:
            return try Self.hasMovieVideo(file, size: size)
        }
    }

    // Format references: FFmpeg n6.1.2 libavformat/mov.c (mov_read_hdlr),
    // matroska.h and matroskadec.c. Both formats also carry audio-only files.
    // Only inspect metadata at known offsets. Bound seeks even with many nested entries.
    private static func hasMovieVideo(_ file: FileHandle, size: Int) throws -> Bool {
        var remaining = 8_192
        var video = false
        var media = false
        let path = ["moov", "trak", "mdia", "hdlr"]
        func inspect(_ range: Range<Int>, level: Int) throws {
            var offset = range.lowerBound
            while remaining > 0, offset <= range.upperBound - 8 {
                remaining -= 1
                try Task.checkCancellation()
                try file.seek(toOffset: UInt64(offset))
                let bytes = Array(try file.read(upToCount: 28) ?? Data())
                guard let atom = atomSize(bytes, remaining: range.upperBound - offset, allowsToEnd: true) else { return }
                let tag = String(decoding: bytes[4..<8], as: UTF8.self)
                if level == 0, tag == "mdat", atom.length > atom.header { media = true }
                if !video, tag == path[level] {
                    if level == path.count - 1 {
                        let subtype = atom.header + 8
                        video = min(atom.length, bytes.count) >= subtype + 4
                            && bytes[subtype..<(subtype + 4)].elementsEqual("vide".utf8)
                    } else {
                        try inspect((offset + atom.header)..<(offset + atom.length), level: level + 1)
                    }
                }
                if video && (level > 0 || media) { return }
                offset += atom.length
            }
        }
        try inspect(0..<size, level: 0)
        return video && media
    }

    private static func hasEBMLVideo(_ file: FileHandle, segment: Range<Int>) throws -> Bool {
        var remaining = 16_384
        var videoTracks = Set<Int>()
        var observedBlocks = Set<Int>()
        // Fixed hierarchy. Unknown sizes are only valid for Segment and Cluster.
        enum Container { case segment, tracks, entry, cluster, blockGroup }
        func inspect(_ range: Range<Int>, in parent: Container) throws -> Bool {
            var track: Int?
            var isVideo = false
            var offset = range.lowerBound
            while remaining > 0, offset < range.upperBound {
                remaining -= 1
                try Task.checkCancellation()
                try file.seek(toOffset: UInt64(offset))
                let bytes = Array(try file.read(upToCount: min(24, range.upperBound - offset)) ?? Data())
                var start = 0
                guard let id = ebmlField(bytes, offset: &start, unmask: false),
                      let size = ebmlField(bytes, offset: &start, unmask: true,
                                           allowUnknown: parent == .segment && id == 0x1f43b675),
                      size <= range.upperBound - offset - start else { return false }
                let end = size == -1 ? range.upperBound : offset + start + size
                let content = (offset + start)..<end
                switch (parent, id) {
                case (.segment, 0x1654ae6b):
                    if try inspect(content, in: .tracks) { return true }
                case (.tracks, 0xae):
                    if try inspect(content, in: .entry) { return true }
                case (.entry, 0x83), (.entry, 0xd7):
                    guard (1...8).contains(size), start + size <= bytes.count else { return false }
                    let value = bytes[start..<(start + size)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                    if id == 0x83 { isVideo = value == 1 } else { track = Int(exactly: value) }
                case (.segment, 0x1f43b675):
                    if try inspect(content, in: .cluster) { return true }
                case (.cluster, 0xa0):
                    if try inspect(content, in: .blockGroup) { return true }
                case (.cluster, 0xa3), (.blockGroup, 0xa1):
                    // VINT track number, two-byte timestamp, flags, nonempty frame.
                    var cursor = start
                    if let number = ebmlField(bytes, offset: &cursor, unmask: true, trackNumber: true),
                       number > 0, cursor + 3 < start + size {
                        if videoTracks.contains(number) { return true }
                        observedBlocks.insert(number)
                    }
                default: break
                }
                offset = end
            }
            if parent == .entry, let track, track > 0, isVideo {
                if observedBlocks.contains(track) { return true }
                videoTracks.insert(track)
            }
            return false
        }
        return try inspect(segment, in: .segment)
    }
}

/// RIFF/AVI and OpenDML framing. Stream IDs and DV types follow the public AVI
/// demuxer in FFmpeg n6.1.2, libavformat/avidec.c (strh and get_stream_idx).
private struct AVIInspection {
    private struct Chunk {
        let tag: String
        let type: String?
        let contents: Range<Int>
        let next: Int
    }

    let file: FileHandle
    private var remainingChunks = 16_384

    init(file: FileHandle) { self.file = file }

    mutating func hasVideo(size: Int) throws -> Bool {
        var position = 0
        var tracks = Set<Int>()
        while position < size {
            guard let riff = try chunk(at: position, limit: size), riff.tag == "RIFF",
                  riff.type == (position == 0 ? "AVI " : "AVIX") else { return false }
            var child = riff.contents.lowerBound
            while child < riff.contents.upperBound {
                guard let list = try chunk(at: child, limit: riff.contents.upperBound) else { return false }
                if list.type == "hdrl", position == 0 {
                    tracks = try videoTracks(in: list.contents)
                }
                if list.type == "movi", !tracks.isEmpty,
                   try hasVideoChunk(in: list.contents, tracks: tracks, depth: 0) { return true }
                child = list.next
            }
            position = riff.next
        }
        return false
    }

    private mutating func videoTracks(in range: Range<Int>) throws -> Set<Int> {
        var result = Set<Int>()
        var stream = 0
        var position = range.lowerBound
        while position < range.upperBound, stream < 100 {
            guard let list = try chunk(at: position, limit: range.upperBound) else { return [] }
            if list.type == "strl" {
                if try isVideoStream(list.contents) { result.insert(stream) }
                stream += 1
            }
            position = list.next
        }
        return result
    }

    private mutating func isVideoStream(_ range: Range<Int>) throws -> Bool {
        var position = range.lowerBound
        var hasVideoHeader = false
        var hasBitmapFormat = false
        while position < range.upperBound {
            guard let section = try chunk(at: position, limit: range.upperBound) else { return false }
            if section.tag == "strh", section.contents.count >= 36 {
                let fields = try read(section.contents.lowerBound, count: 8)
                guard fields.count == 8 else { return false }
                let streamType = String(decoding: fields[..<4], as: UTF8.self)
                let handler = String(decoding: fields[4..<8], as: UTF8.self)
                if ["iavs", "ivas"].contains(streamType), ["dvsd", "dvhd", "dvsl"].contains(handler) { return true }
                hasVideoHeader = streamType == "vids" && section.contents.count >= 48
            }
            if section.tag == "strf", section.contents.count >= 40 {
                let bitmap = try read(section.contents.lowerBound, count: 12)
                guard bitmap.count == 12 else { return false }
                let headerSize = littleEndian(bitmap[..<4])
                hasBitmapFormat = headerSize >= 40 && headerSize <= section.contents.count
                    && littleEndian(bitmap[4..<8]) != 0 && littleEndian(bitmap[8..<12]) != 0
            }
            position = section.next
        }
        return hasVideoHeader && hasBitmapFormat
    }

    private mutating func hasVideoChunk(in range: Range<Int>, tracks: Set<Int>, depth: Int) throws -> Bool {
        guard depth < 8 else { return false }
        var position = range.lowerBound
        while position < range.upperBound {
            guard let frame = try chunk(at: position, limit: range.upperBound) else { return false }
            let id = Array(frame.tag.utf8.prefix(2))
            if !frame.contents.isEmpty, id.count == 2, (48...57).contains(id[0]), (48...57).contains(id[1]),
               frame.tag.hasSuffix("db") || frame.tag.hasSuffix("dc") {
                let stream = Int(id[0] - 48) * 10 + Int(id[1] - 48)
                if tracks.contains(stream) { return true }
            }
            if frame.type == "rec ", try hasVideoChunk(in: frame.contents, tracks: tracks, depth: depth + 1) {
                return true
            }
            position = frame.next
        }
        return false
    }

    private mutating func chunk(at position: Int, limit: Int) throws -> Chunk? {
        guard remainingChunks > 0, limit - position >= 8 else { return nil }
        try Task.checkCancellation()
        remainingChunks -= 1
        let header = try read(position, count: min(12, limit - position))
        guard header.count >= 8 else { return nil }
        let tag = String(decoding: header[..<4], as: UTF8.self)
        let length = littleEndian(header[4..<8])
        var start = position + 8
        let padding = length % 2
        guard length <= limit - start - padding else { return nil }
        let end = start + length
        let type: String?
        if tag == "LIST" || tag == "RIFF" {
            guard length >= 4, header.count >= 12 else { return nil }
            type = String(decoding: header[8..<12], as: UTF8.self)
            start += 4
        } else {
            type = nil
        }
        return Chunk(tag: tag, type: type, contents: start..<end, next: end + padding)
    }

    private func read(_ offset: Int, count: Int) throws -> [UInt8] {
        try file.seek(toOffset: UInt64(offset))
        return Array(try file.read(upToCount: count) ?? Data())
    }

    private func littleEndian(_ bytes: ArraySlice<UInt8>) -> Int {
        bytes.reversed().reduce(0) { ($0 << 8) | Int($1) }
    }
}

enum MediaResponse: Sendable {
    case redirect(URL)
    case page(Data)
    case media(MediaFormat)
}

/// The shared session runs all delegate callbacks serially. Stop direct media probes as soon as the header
/// is known. For downloads only the header and the current chunk stay in memory.
final class MediaTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Purpose { case normal, segment, preview }
    private static let shared = MediaTransfer()
    // This dictionary and every transfer are accessed only on session.delegateQueue.
    private var active: [Int: Transfer] = [:]
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        #if DEBUG && targetEnvironment(simulator) && !SWIFT_PACKAGE
        PreviewFixture.configure(config)
        #endif
        config.httpMaximumConnectionsPerHost = 4
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 900
        return URLSession(configuration: config, delegate: shared, delegateQueue: nil)
    }()

    static func get(_ url: URL, referer: URL?, destination: URL?) async throws -> MediaResponse {
        try await get(url, referer: referer, destination: destination, progress: nil)
    }

    // Wikimedia requests identify the application and a public contact address.
    // Never include a device ID, filename, or the user's account in the agent.
    static func userAgent(for url: URL) -> String {
        if ShareURL.matches(url, "wikimedia.org") {
            let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            let version = raw.flatMap { $0.range(of: #"^[0-9]+(\.[0-9]+){0,3}$"#, options: .regularExpression) == nil ? nil : $0 }
            return "iToolbox/\(version ?? "1") (https://github.com/2718056795-tech/iToolbox)"
        }
        return "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    }

    static func get(_ url: URL, referer: URL?, destination: URL?, progress: Progress?, purpose: Purpose = .normal) async throws -> MediaResponse {
        try Task.checkCancellation()
        var request = URLRequest(url: try ShareURL.secure(url))
        request.setValue(userAgent(for: url), forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.6", forHTTPHeaderField: "Accept-Language")
        // Match the upstream public PinResource request only. Redirects create fresh requests.
        if purpose == .normal, destination == nil, url.host?.lowercased() == "www.pinterest.com",
           url.path == "/resource/PinResource/get/" || url.path == "/resource/PinResource/get" {
            request.setValue("www/[username].js", forHTTPHeaderField: "X-Pinterest-PWS-Handler")
        }
        if let referer, let origin = ShareURL.origin(referer) {
            request.setValue(origin.absoluteString, forHTTPHeaderField: "Referer")
        }
        if purpose == .preview { request.timeoutInterval = 12 }
        let task = session.dataTask(with: request)
        let queue = session.delegateQueue
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // Cancellation may arrive before registration. Recheck after enqueuing the start.
                queue.addOperation {
                    shared.active[task.taskIdentifier] = Transfer(destination: destination, progress: progress, purpose: purpose, continuation: continuation)
                    task.resume()
                }
                if Task.isCancelled { queue.addOperation { task.cancel() } }
            }
        } onCancel: {
            queue.addOperation {
                if shared.active[task.taskIdentifier] != nil { task.cancel() }
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Resolve each hop outside URLSession so an untrusted Location cannot override URL policy.
        active[task.taskIdentifier]?.result = request.url.map { .success(.redirect($0)) } ?? .failure(LinkError.redirect)
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let transfer = active[dataTask.taskIdentifier], transfer.result == nil else { return completionHandler(.cancel) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            let hint = http?.value(forHTTPHeaderField: "Retry-After")
            transfer.result = .failure(LinkError.responseFailure(status: status, retryAfter: hint))
            return completionHandler(.cancel)
        }
        if http.value(forHTTPHeaderField: "Content-Encoding") == nil { transfer.expected = response.expectedContentLength }
        if transfer.expected > transfer.fileLimit {
            transfer.result = .failure(transfer.sizeError)
            return completionHandler(.cancel)
        }
        if transfer.expected > 0 { transfer.progress?.totalUnitCount = transfer.expected }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        active[dataTask.taskIdentifier]?.append(data, to: dataTask)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        active.removeValue(forKey: task.taskIdentifier)?.finish(error)
    }
}

private final class Transfer {
    let progress: Progress?
    private let destination: URL?
    private let continuation: CheckedContinuation<MediaResponse, Error>
    var result: Result<MediaResponse, Error>?
    private var buffer = Data()
    private var handle: FileHandle?
    private var received = 0
    var expected: Int64 = -1
    private var format: MediaFormat?
    private let pageLimit = 6 * 1024 * 1024
    let purpose: MediaTransfer.Purpose
    var fileLimit: Int {
        switch purpose {
        case .normal: return MediaFormat.maximumFileBytes
        case .segment: return 32_000_000
        case .preview: return 4_000_000
        }
    }
    var sizeError: Error { purpose == .segment ? HLSDownloadError.largeSegment : LinkError.tooLarge }

    init(destination: URL?, progress: Progress?, purpose: MediaTransfer.Purpose, continuation: CheckedContinuation<MediaResponse, Error>) {
        self.progress = progress
        self.purpose = purpose
        self.destination = destination
        self.continuation = continuation
    }

    func append(_ data: Data, to dataTask: URLSessionDataTask) {
        guard result == nil else { return }
        received += data.count
        do {
            guard received <= fileLimit else { throw sizeError }
            if purpose != .normal {
                buffer.append(data)
                return
            }
            if let progress, received == expected || Int64(received) - progress.completedUnitCount >= 256_000 {
                progress.completedUnitCount = Int64(received)
            }
            if let handle {
                try handle.write(contentsOf: data)
                return
            }
            buffer.append(data)
            if received < 128 { return }
            if received - data.count < MediaFormat.probeLength { format = MediaFormat.detect(buffer) }
            if let format {
                guard let destination else {
                    result = .success(.media(format))
                    dataTask.cancel()
                    return
                }
                try buffer.write(to: destination, options: .withoutOverwriting)
                handle = try FileHandle(forWritingTo: destination)
                try handle?.seekToEnd()
                buffer = Data()
            } else if destination != nil, received >= MediaFormat.probeLength {
                throw LinkError.invalidFile
            } else if received > pageLimit {
                throw LinkError.oversized
            }
        } catch {
            result = .failure(error is LinkError || error is HLSDownloadError ? error : LinkError.storage)
            dataTask.cancel()
        }
    }

    func finish(_ error: Error?) {
        do {
            try handle?.close()
            if let result {
                continuation.resume(with: result)
            } else if let error {
                throw error
            } else if purpose == .segment && expected > 0 && received < expected {
                // No bytes have been appended to the movie yet. Request just this part again.
                throw URLError(.networkConnectionLost)
            } else if received == 0 || (expected >= 0 && received != expected) {
                throw LinkError.invalidFile
            } else if purpose != .normal {
                continuation.resume(returning: .page(buffer))
            } else if let detected = format ?? MediaFormat.detect(buffer) {
                if let destination, handle == nil {
                    try buffer.write(to: destination, options: .withoutOverwriting)
                }
                continuation.resume(returning: .media(detected))
            } else if destination == nil {
                continuation.resume(returning: .page(buffer))
            } else {
                throw LinkError.invalidFile
            }
        } catch {
            continuation.resume(throwing: error)
        }
    }
}
