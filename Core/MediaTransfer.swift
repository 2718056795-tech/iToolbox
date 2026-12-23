import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Sniff bytes rather than trusting a URL suffix, a server-supplied filename or a login page's MIME type.
struct MediaFormat: Equatable, Sendable {
    let kind: MediaKind
    let ext: String

    static func detect(_ header: Data) -> MediaFormat? {
        let b = Array(header.prefix(16))
        guard b.count >= 12 else { return nil }
        if b.starts(with: [0xff, 0xd8, 0xff]) { return .init(kind: .image, ext: "jpg") }
        if b.starts(with: [137,80,78,71,13,10,26,10]) { return .init(kind: .image, ext: "png") }
        if b.starts(with: "GIF89a".utf8) || b.starts(with: "GIF87a".utf8) { return .init(kind: .image, ext: "gif") }
        if b.starts(with: "RIFF".utf8), b[8...].starts(with: "WEBP".utf8) { return .init(kind: .image, ext: "webp") }
        if b.starts(with: [0x1a, 0x45, 0xdf, 0xa3]), header.prefix(128).range(of: Data("webm".utf8)) != nil {
            return .init(kind: .video, ext: "webm")
        }
        guard b[4...].starts(with: "ftyp".utf8) else { return nil }
        switch String(decoding: b[8...11], as: UTF8.self) {
        case "avif", "avis": return .init(kind: .image, ext: "avif")
        case "heic", "heix", "hevc", "hevx", "mif1", "msf1": return .init(kind: .image, ext: "heic")
        case "qt  ": return .init(kind: .video, ext: "mov")
        case "isom", "mp41", "mp42", "avc1", "iso2", "iso4", "iso5", "iso6", "hvc1", "M4V ", "dash", "MSNV":
            return .init(kind: .video, ext: "mp4")
        default: return nil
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
            if received - data.count < 128 { format = MediaFormat.detect(buffer) }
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
            } else if destination != nil {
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
