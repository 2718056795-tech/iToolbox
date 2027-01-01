import Foundation

/// IPv4 bytes in network byte order. Binding to Wi-Fi alone does not exclude routed traffic.
struct DriveSubnet {
    let address: Data
    let mask: Data

    var host: String { address.map { String($0) }.joined(separator: ".") }

    func contains(_ peer: Data) -> Bool {
        guard address.count == 4, peer.count == 4, mask.count == 4,
              mask.contains(where: { $0 != 0 }), address != peer else { return false }
        for ((local, remote), bits) in zip(zip(address, peer), mask) where local & bits != remote & bits {
            return false
        }
        return true
    }
}

enum DriveRequest: Equatable {
    static let headerLimit = 16 * 1024
    static let nameByteLimit = 220
    static let fileLimit = 64 * 1024 * 1024
    static let countLimit = 32
    static let totalLimit = 256 * 1024 * 1024

    case portal
    case list
    case download(UUID)
    case upload(name: String, size: Int)

    enum Failure: Error {
        case invalid, forbidden, badPIN, tooLarge
    }

    static func validName(_ name: String) -> Bool {
        let excluded = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/\\:*?\"<>|"))
        return !name.isEmpty && name.utf8.count <= nameByteLimit && !name.hasPrefix(".") && !name.hasSuffix(".")
            && name.rangeOfCharacter(from: excluded) == nil
            && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Expects just the header bytes preceding CRLF CRLF. A connection carries one request.
    static func parse(_ bytes: Data, authority: String, pin: String) throws -> DriveRequest {
        guard !bytes.isEmpty, bytes.count <= headerLimit,
              let header = String(data: bytes, encoding: .utf8) else { throw Failure.invalid }
        let lines = header.components(separatedBy: "\r\n")
        let start = lines[0].components(separatedBy: " ")
        guard start.count == 3, start[2] == "HTTP/1.1" else { throw Failure.invalid }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex,
                  line[..<colon].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }),
                  !line.contains("\r"), !line.contains("\n") else { throw Failure.invalid }
            let key = line[..<colon].lowercased()
            guard fields[key] == nil else { throw Failure.invalid }
            fields[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard fields["host"] == authority,
              fields["origin"] == nil || fields["origin"] == "http://\(authority)" else { throw Failure.forbidden }
        guard fields["transfer-encoding"] == nil, fields["expect"] == nil else { throw Failure.invalid }
        let method = start[0], path = start[1]
        if method == "GET" {
            guard (fields["content-length"] ?? "0") == "0" else { throw Failure.invalid }
            if path == "/" { return .portal }
        }
        guard let code = fields["x-drive-pin"] else { throw Failure.forbidden }
        guard code == pin else { throw Failure.badPIN }
        if method == "GET" {
            if path == "/files" { return .list }
            if path.hasPrefix("/files/"), let id = UUID(uuidString: String(path.dropFirst(7))) {
                return .download(id)
            }
        } else if method == "PUT", path == "/inbox" {
            guard fields["origin"] != nil, fields["content-type"] == "application/octet-stream",
                  let name = fields["x-file-name"]?.removingPercentEncoding, validName(name),
                  let digits = fields["content-length"], digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let count = Int(digits) else { throw Failure.invalid }
            guard count <= fileLimit else { throw Failure.tooLarge }
            return .upload(name: name, size: count)
        }
        throw Failure.invalid
    }
}
