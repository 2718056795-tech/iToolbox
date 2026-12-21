import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

enum ExitSource: String, CaseIterable {
    case ipinfo = "IPinfo", ipw = "IPW.cn", ipify = "ipify"

    // The requested family and the returned address must agree. A proxy or
    // NAT64 network can still produce a different family for some endpoints.
    func endpoint(_ family: NetworkFamily) -> String {
        switch self {
        case .ipinfo: return family == .v4 ? "https://ipinfo.io/json" : "https://v6.ipinfo.io/json"
        case .ipw: return family == .v4 ? "https://4.ipw.cn/" : "https://6.ipw.cn/"
        case .ipify: return family == .v4 ? "https://api4.ipify.org?format=json" : "https://api6.ipify.org?format=json"
        }
    }
}

enum ExitProblem: Error, Equatable {
    case offline, expired, dns, unreachable, secureConnection, blocked, rateLimited
    case http(Int), invalid, wrongFamily, nonPublic, other

    init(_ error: Error) {
        if let problem = error as? ExitProblem { self = problem; return }
        switch (error as? URLError)?.code {
        case .timedOut: self = .expired
        case .notConnectedToInternet: self = .offline
        case .dataNotAllowed, .internationalRoamingOff: self = .blocked
        case .cannotFindHost, .dnsLookupFailed: self = .dns
        case .networkConnectionLost, .cannotConnectToHost: self = .unreachable
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid: self = .secureConnection
        default: self = .other
        }
    }

    var message: String {
        switch self {
        case .offline: "网络不可用"
        case .expired: "请求超时"
        case .dns: "域名解析失败"
        case .unreachable: "连接失败"
        case .secureConnection: "安全连接失败"
        case .blocked: "系统限制了网络访问"
        case .rateLimited: "查询次数受限"
        case .http(let status): "服务返回 HTTP \(status)"
        case .invalid: "返回内容无法识别"
        case .wrongFamily: "返回了另一种地址"
        case .nonPublic: "未返回公网地址"
        case .other: "请求未完成"
        }
    }
}

struct ExitAttempt {
    let source: ExitSource
    let error: ExitProblem?
}

struct ExitOutcome {
    let family: NetworkFamily
    let result: NetworkExit?
    let attempts: [ExitAttempt]
}

enum ExitLookup {
    typealias Response = (status: Int, body: Data)

    static func lookup(_ family: NetworkFamily,
                       fetch: (ExitSource, NetworkFamily) async throws -> Response) async -> ExitOutcome {
        var attempts = [ExitAttempt]()
        for source in ExitSource.allCases {
            if Task.isCancelled { break }
            do {
                let response = try await fetch(source, family)
                try Task.checkCancellation()
                let entry = try parse(response, source: source, family: family)
                attempts.append(ExitAttempt(source: source, error: nil))
                return ExitOutcome(family: family, result: entry, attempts: attempts)
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { break }
                let problem = ExitProblem(error)
                attempts.append(ExitAttempt(source: source, error: problem))
                if problem == .blocked { break }
            }
        }
        return ExitOutcome(family: family, result: nil, attempts: attempts)
    }

    private static func parse(_ response: Response, source: ExitSource, family: NetworkFamily) throws -> NetworkExit {
        if response.status == 429 { throw ExitProblem.rateLimited }
        guard (200..<300).contains(response.status) else { throw ExitProblem.http(response.status) }
        guard response.body.count <= 32_768 else { throw ExitProblem.invalid }
        let fields: [String: Any]
        if source == .ipw {
            guard let text = String(data: response.body, encoding: .utf8) else { throw ExitProblem.invalid }
            fields = ["ip": text]
        } else {
            guard let json = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any] else {
                throw ExitProblem.invalid
            }
            fields = json
        }
        func field(_ name: String) -> String? {
            guard let value = (fields[name] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty, value.count <= 160,
                  value.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            return value
        }
        guard let raw = field("ip") else { throw ExitProblem.invalid }
        let ip = try normalized(raw, for: family)
        let area = ["country", "region", "city"].compactMap(field).joined(separator: " · ")
        return NetworkExit(family, ip: ip, place: area.isEmpty ? "—" : area,
                           carrier: field("org") ?? "—", provider: source.rawValue)
    }

    // Parse strictly, reject common private, local and multicast answers and
    // normalize IPv6 before history comparison. No DNS lookups here.
    private static func normalized(_ raw: String, for family: NetworkFamily) throws -> String {
        let isV6 = raw.contains(":")
        let af = isV6 ? AF_INET6 : AF_INET
        var bytes = [UInt8](repeating: 0, count: 16)
        guard raw.utf8.count < Int(INET6_ADDRSTRLEN),
              raw.withCString({ inet_pton(af, $0, &bytes) }) == 1 else { throw ExitProblem.invalid }
        guard isV6 == (family == .v6) else { throw ExitProblem.wrongFamily }
        if isV6 {
            guard bytes[0] & 0xe0 == 0x20 else { throw ExitProblem.nonPublic }
        } else {
            switch (bytes[0], bytes[1]) {
            case (0, _), (10, _), (127, _), (169, 254), (172, 16...31), (192, 168),
                 (100, 64...127), (198, 18...19), (224..., _): throw ExitProblem.nonPublic
            default: break
            }
        }
        var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(af, &bytes, &text, socklen_t(INET6_ADDRSTRLEN)) != nil else { throw ExitProblem.invalid }
        return String(cString: text)
    }
}
