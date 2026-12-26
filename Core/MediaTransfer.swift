import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sniff bytes rather than trusting a URL suffix, a server-supplied filename or a login page's MIME type.
struct MediaFormat: Hashable, Sendable {
    let kind: MediaKind
    let ext: String
    static let probeLength = 4100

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
        guard b[4...].starts(with: "ftyp".utf8) else { return nil }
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

    private static func ebmlField(_ bytes: [UInt8], offset: inout Int, unmask: Bool, allowUnknown: Bool = false) -> Int? {
        guard offset < bytes.count, bytes[offset] != 0 else { return nil }
        let first = bytes[offset]
        let width = first.leadingZeroBitCount + 1
        guard width <= (unmask ? 8 : 4), width <= bytes.count - offset else { return nil }
        let marker = UInt8(0x80 >> (width - 1))
        var value = Int(unmask ? first ^ marker : first)
        for byte in bytes[(offset + 1)..<(offset + width)] { value = (value << 8) | Int(byte) }
        offset += width
        if unmask, value == (1 << (7 * width)) - 1 { return allowUnknown ? -1 : nil }
        return value
    }

    /// Reject truncated containers before exporting files that require another player.
    /// This checks framing and media payload, independently of the installed codecs.
    func validatesVideoContainer(at url: URL) throws -> Bool {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let bytes = Array(try file.read(upToCount: Self.probeLength) ?? Data())
        guard size > 12, Self.detect(Data(bytes)) == self else { return false }
        switch ext {
        case "avi":
            let declared = bytes[4..<8].reversed().reduce(0) { ($0 << 8) | Int($1) }
            guard declared >= 16, declared <= size - 8 else { return false }
            let end = declared + 8
            var position = 12
            var header = false
            var payload = false
            // OpenDML AVI may append more RIFF chunks after the first movie list.
            for _ in 0..<4096 where position <= end - 8 {
                try file.seek(toOffset: UInt64(position))
                let chunk = Array(try file.read(upToCount: 12) ?? Data())
                guard chunk.count >= 8 else { break }
                let length = chunk[4..<8].reversed().reduce(0) { ($0 << 8) | Int($1) }
                guard length <= end - position - 8 else { return false }
                if length > 4, chunk.starts(with: "LIST".utf8), chunk.count == 12 {
                    if chunk[8...].starts(with: "hdrl".utf8) { header = true }
                    if chunk[8...].starts(with: "movi".utf8) { payload = true }
                }
                if header, payload { return true }
                position += 8 + length + (length % 2)
            }
            return false
        case "webm", "mkv":
            var offset = 4
            guard let length = Self.ebmlField(bytes, offset: &offset, unmask: true),
                  length < bytes.count - offset else { return false }
            offset += length
            guard Self.ebmlField(bytes, offset: &offset, unmask: false) == 0x18538067,
                  let segmentLength = Self.ebmlField(bytes, offset: &offset, unmask: true, allowUnknown: true),
                  segmentLength <= size - offset else { return false }
            let end = segmentLength == -1 ? size : offset + segmentLength
            var tracks = false
            for _ in 0..<4096 where offset < end {
                try file.seek(toOffset: UInt64(offset))
                let element = Array(try file.read(upToCount: 12) ?? Data())
                var headerLength = 0
                guard let id = Self.ebmlField(element, offset: &headerLength, unmask: false),
                      let length = Self.ebmlField(element, offset: &headerLength, unmask: true, allowUnknown: true),
                      length <= end - offset - headerLength else { return false }
                if id == 0x1654ae6b, length > 0 { tracks = true }
                if id == 0x1f43b675, tracks {
                    return length != 0 && offset + headerLength < end
                }
                guard length >= 0 else { return false }
                offset += headerLength + length
            }
            return false
        default:
            var offset = 0
            var header = false
            var payload = false
            // ISO BMFF boxes can be larger than the probe. Seek past them without loading their data.
            for _ in 0..<4096 where offset <= size - 8 {
                try file.seek(toOffset: UInt64(offset))
                let box = Array(try file.read(upToCount: 16) ?? Data())
                guard box.count >= 8 else { break }
                let shortLength = box[..<4].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                let kind = String(decoding: box[4..<8], as: UTF8.self)
                let headerLength = shortLength == 1 ? 16 : 8
                let length: UInt64
                if shortLength == 1, box.count >= 16 {
                    length = box[8..<16].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                } else {
                    length = shortLength == 0 ? UInt64(size - offset) : shortLength
                }
                guard length >= UInt64(headerLength), length <= UInt64(size - offset) else { return false }
                if kind == "moov", length > UInt64(headerLength) { header = true }
                if kind == "mdat", length > UInt64(headerLength) { payload = true }
                if header, payload { return true }
                offset += Int(length)
            }
            return false
        }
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

    static func get(_ url: URL, referer: URL?, destination: URL?, progress: Progress?, purpose: Purpose = .normal) async throws -> MediaResponse {
        try Task.checkCancellation()
        var request = URLRequest(url: try ShareURL.secure(url))
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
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
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            transfer.result = .failure(LinkError.http(status))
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
        case .normal: return 512_000_000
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
