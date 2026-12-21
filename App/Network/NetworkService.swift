import Foundation
import Network

struct NetworkComparison {
    let latency: Double?
    let samples: Int
    let megabits: Double?

    init(probes: [NetworkInterval], transfer: NetworkInterval? = nil, bytes: Int = 0) {
        let valid = probes.filter { transfer?.contains($0) ?? true }
        latency = NetworkInterval.median(valid)
        samples = valid.count
        if let transfer, transfer.milliseconds > 0 {
            megabits = Double(bytes) * 8 / transfer.milliseconds / 1_000
        } else {
            megabits = nil
        }
    }
}

/// Created for a single foreground operation, only after a user action.
/// Uses the request format of cloudflare/speedtest (MIT). No result upload.
struct NetworkService {
    enum Phase: String, CaseIterable {
        case idle = "空闲"
        case download = "下载中"
        case upload = "上传中"
    }

    private let probes: URLSession
    private let load: URLSession

    init(wifiOnly: Bool = false) {
        let config = URLSessionConfiguration.ephemeral
        config.allowsCellularAccess = !wifiOnly
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.timeoutIntervalForResource = 25
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        probes = URLSession(configuration: config)
        load = URLSession(configuration: config)
    }

    func close() {
        probes.invalidateAndCancel()
        load.invalidateAndCancel()
    }

    private func request(_ url: String, session: URLSession, upload: Int = 0,
                         timeout: TimeInterval) async throws -> (Data, NetworkInterval) {
        try Task.checkCancellation()
        guard let endpoint = URL(string: url) else { throw URLError(.badURL) }
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        if upload > 0 {
            request.httpMethod = "POST"
            request.httpBody = Data(repeating: 48, count: upload)
            request.setValue("text/plain;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        }
        let start = ProcessInfo.processInfo.systemUptime
        let (body, response) = try await session.data(for: request)
        let end = ProcessInfo.processInfo.systemUptime
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              http.url?.host == endpoint.host else { throw URLError(.badServerResponse) }
        return (body, NetworkInterval(start: start, end: end))
    }

    private struct ExitResponse: Decodable {
        let ip: String
        let country, region, city, org: String?
    }

    func lookup(_ family: NetworkFamily) async -> NetworkExit? {
        let url = family == .v4 ? "https://ipinfo.io/json" : "https://v6.ipinfo.io/json"
        guard let (data, _) = try? await request(url, session: probes, timeout: 7),
              let info = try? JSONDecoder().decode(ExitResponse.self, from: data) else { return nil }
        switch family {
        case .v4: guard IPv4Address(info.ip) != nil else { return nil }
        case .v6: guard IPv6Address(info.ip) != nil else { return nil }
        }
        let area = [info.country, info.region, info.city].compactMap { $0 }.joined(separator: " · ")
        return NetworkExit(family, ip: info.ip, place: area.isEmpty ? "—" : area, carrier: info.org ?? "—")
    }

    private func traffic(upload: Bool, bytes: Int) async throws -> NetworkInterval {
        let endpoint = upload ? "__up" : "__down"
        let url = "https://speed.cloudflare.com/\(endpoint)?bytes=\(bytes)&id=\(UUID().uuidString)"
        let (body, timing) = try await request(url, session: bytes == 0 ? probes : load,
                                               upload: upload ? bytes : 0, timeout: bytes == 0 ? 3 : 15)
        guard upload || body.count == bytes else { throw URLError(.badServerResponse) }
        return timing
    }

    func ping() async throws -> NetworkInterval {
        try await traffic(upload: false, bytes: 0)
    }

    private func collect(_ count: Int) async throws -> [NetworkInterval] {
        var results = [NetworkInterval]()
        for index in 0..<count {
            if index > 0 { try await Task.sleep(for: .milliseconds(200)) }
            if let probe = try? await ping() { results.append(probe) }
            try Task.checkCancellation()
        }
        return results
    }

    func measure(_ phase: Phase) async throws -> NetworkComparison {
        if phase == .idle {
            _ = try? await ping() // warm up TLS; do not include it in the median
            return NetworkComparison(probes: try await collect(3))
        }
        let bytes = phase == .download ? 8_000_000 : 4_000_000
        async let transfer = traffic(upload: phase == .upload, bytes: bytes)
        try await Task.sleep(for: .milliseconds(30))
        let samples = try await collect(5)
        return NetworkComparison(probes: samples, transfer: try await transfer, bytes: bytes)
    }
}
