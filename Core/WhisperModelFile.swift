import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Only this tagged, multilingual GGML artifact is accepted, including when
/// chosen from Files. Bytes are authenticated before the C++ parser sees them.
enum WhisperModelFile {
    static let name = "ggml-small-q5_1.bin"
    static let bytes: Int64 = 190_085_487
    static let sha256 = "ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb"
    static let remote = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small-q5_1.bin")!

    enum Issue: LocalizedError {
        case untrusted, invalid, missing, storage, network
        var errorDescription: String? {
            switch self {
            case .untrusted: return "下载跳转到了未授权的地址，已停止。可从文件夹导入模型。"
            case .invalid: return "模型大小或校验值不符，请重新下载 ggml-small-q5_1.bin。"
            case .missing: return "本机未找到 Whisper 模型，请先下载或导入。"
            case .storage: return "无法保存语音模型，请检查本机可用空间。"
            case .network: return "无法从 Hugging Face 下载。请检查网络，或从其他设备下载后导入。"
            }
        }
    }

    static func accepts(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              url.port == nil || url.port == 443, url.user == nil, url.password == nil else { return false }
        return ["huggingface.co", "hf.co"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func available(at url: URL) -> Bool {
        guard url.isFileURL,
              let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        else { return false }
        return info.isRegularFile == true && info.isSymbolicLink != true && info.fileSize == Int(bytes)
    }

    #if canImport(CryptoKit)
    static func check(_ file: URL, progress: Progress? = nil) async throws {
        try await check(file, count: bytes, digest: sha256, progress: progress)
    }

    static func check(_ file: URL, count: Int64, digest: String, progress: Progress?) async throws {
        try Task.checkCancellation()
        guard file.isFileURL,
              let info = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == Int(count)
        else { throw Issue.invalid }
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        progress?.totalUnitCount = count
        progress?.completedUnitCount = 0
        var hash = SHA256()
        var size: Int64 = 0
        while size < count {
            try Task.checkCancellation()
            if progress?.isCancelled == true { throw CancellationError() }
            guard let block = try input.read(upToCount: Int(min(1_048_576, count - size))),
                  !block.isEmpty else { throw Issue.invalid }
            hash.update(data: block)
            size += Int64(block.count)
            progress?.completedUnitCount = size
            // Hashing a 190 MB model is synchronous. Yield so a caller on the
            // main actor can still refresh the transcript screen and answer
            // accessibility queries while verification continues.
            await Task.yield()
        }
        try Task.checkCancellation()
        let extra = try input.read(upToCount: 1)
        guard extra?.isEmpty != false,
              hash.finalize().map({ String(format: "%02x", $0) }).joined() == digest else { throw Issue.invalid }
    }
    #endif
}

/// A short-lived session with one task. No cookies, auth storage, analytics,
/// redirects to arbitrary domains, unbounded responses, or memory buffering.
final class WhisperModelDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let output: URL
    private let progress: Progress
    private let completion: CheckedContinuation<Void, Error>
    // The URLSession delegate queue is serial. Only callbacks touch these fields.
    private var issue: Error?
    private var saved = false
    private var hops = 0

    private init(output: URL, progress: Progress, completion: CheckedContinuation<Void, Error>) {
        self.output = output
        self.progress = progress
        self.completion = completion
    }

    static func fetch(into output: URL, progress: Progress) async throws {
        try Task.checkCancellation()
        guard output.isFileURL, !FileManager.default.fileExists(atPath: output.path) else {
            throw WhisperModelFile.Issue.storage
        }
        progress.totalUnitCount = WhisperModelFile.bytes
        progress.completedUnitCount = 0
        let cancel = Progress(totalUnitCount: 1)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
                let delegate = WhisperModelDownload(output: output, progress: progress, completion: completion)
                let config = URLSessionConfiguration.ephemeral
                config.urlCache = nil
                config.urlCredentialStorage = nil
                config.httpShouldSetCookies = false
                config.httpCookieStorage = nil
                config.timeoutIntervalForRequest = 45
                config.timeoutIntervalForResource = 1800
                let client = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
                let task = client.downloadTask(with: WhisperModelFile.remote)
                cancel.cancellationHandler = { task.cancel() }
                task.resume()
                if cancel.isCancelled || Task.isCancelled { task.cancel() }
            }
        } onCancel: { cancel.cancel() }
        try Task.checkCancellation()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        hops += 1
        guard let url = request.url, WhisperModelFile.accepts(url), hops <= 5 else {
            issue = WhisperModelFile.Issue.untrusted
            return completionHandler(nil)
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten count: Int64, totalBytesExpectedToWrite expected: Int64) {
        guard issue == nil else { return }
        if progress.isCancelled { issue = CancellationError(); downloadTask.cancel(); return }
        guard count <= WhisperModelFile.bytes, expected <= WhisperModelFile.bytes else {
            issue = WhisperModelFile.Issue.invalid
            downloadTask.cancel()
            return
        }
        if count == WhisperModelFile.bytes || count - progress.completedUnitCount >= 262_144 {
            progress.completedUnitCount = count
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo url: URL) {
        guard issue == nil else { return }
        guard let response = downloadTask.response as? HTTPURLResponse, response.statusCode == 200,
              let final = response.url, WhisperModelFile.accepts(final) else {
            issue = WhisperModelFile.Issue.network
            return
        }
        guard WhisperModelFile.available(at: url) else { issue = WhisperModelFile.Issue.invalid; return }
        do {
            try FileManager.default.moveItem(at: url, to: output)
            saved = true
        } catch { issue = WhisperModelFile.Issue.storage }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        if let issue { completion.resume(throwing: issue) }
        else if (error as? URLError)?.code == .cancelled { completion.resume(throwing: CancellationError()) }
        else if error != nil || !saved { completion.resume(throwing: WhisperModelFile.Issue.network) }
        else { completion.resume() }
    }
}
