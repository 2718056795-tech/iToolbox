import Foundation

/// An explicit query uses an ephemeral session. Never forward a detected
/// address to a second service or follow a redirect to another service.
private final class ExitSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct NetworkService {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 5
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config, delegate: ExitSessionDelegate(), delegateQueue: nil)
    }

    func close() { session.invalidateAndCancel() }

    func lookup(_ family: NetworkFamily) async -> ExitOutcome {
        await ExitLookup.lookup(family) { source, kind in
            try Task.checkCancellation()
            guard let url = URL(string: source.endpoint(kind)) else { throw ExitProblem.invalid }
            var request = URLRequest(url: url, timeoutInterval: 4)
            request.setValue(source == .ipw ? "text/plain" : "application/json", forHTTPHeaderField: "Accept")
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            let (body, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.url?.host == url.host else {
                throw ExitProblem.invalid
            }
            return (http.statusCode, body)
        }
    }
}
