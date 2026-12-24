#if os(macOS) && ITB_DRIVE_TEST
import Foundation
import Network

// Neither the client nor the listener resolves names or accepts a non-loopback route.
private let local = IPv4Address.loopback
private func localTCP() -> NWParameters {
    let parameters = NWParameters.tcp
    parameters.requiredInterfaceType = .loopback
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(local), port: .any)
    return parameters
}

private struct Failure: Error {
    let step: String
    init(_ step: String) { self.step = step }
}

/// Only the test thread waits. The listener and client callbacks use independent queues.
private final class Mailbox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private let available = DispatchSemaphore(value: 0)
    private var values: [Value] = []

    func put(_ value: Value) {
        lock.lock()
        values.append(value)
        lock.unlock()
        available.signal()
    }

    func take(seconds: Double = 10) -> Value? {
        guard available.wait(timeout: .now() + seconds) == .success else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return values.removeFirst()
    }
}

private final class Client: @unchecked Sendable {
    private enum Packet { case bytes(Data), closed }
    private let input = Mailbox<Packet>()
    private let connection: NWConnection

    init(port: NWEndpoint.Port) {
        connection = NWConnection(host: .ipv4(local), port: port, using: localTCP())
        connection.start(queue: DispatchQueue(label: "iToolbox.TestClient"))
        receive()
    }

    deinit { connection.cancel() }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 32 * 1024) { [weak self] data, _, done, error in
            guard let self else { return }
            if let data, !data.isEmpty { input.put(.bytes(data)) }
            if done || error != nil { input.put(.closed) }
            else { receive() }
        }
    }

    func send(_ bytes: Data) throws {
        let processed = Mailbox<Bool>()
        connection.send(content: bytes, completion: .contentProcessed { processed.put($0 == nil) })
        guard processed.take() == true else { throw Failure("本机传输失败或超时") }
    }

    func assertPending() throws {
        guard input.take(seconds: 0.35) == nil else { throw Failure("接收确认前已有回复或连接提前关闭") }
    }

    func assertClosedWithoutReply() throws {
        guard case .closed? = input.take() else { throw Failure("停止后仍发送回复或连接未关闭") }
    }

    func response(status: Int) throws -> Data {
        var raw = Data()
        let separator = Data("\r\n\r\n".utf8)
        var bodyStart = 0
        var length = 0
        while true {
            guard case let .bytes(bytes)? = input.take() else { throw Failure("回复不完整或超时") }
            raw.append(bytes)
            guard raw.count <= 1024 * 1024 else { throw Failure("回复超过测试上限") }
            if bodyStart == 0 {
                guard let split = raw.range(of: separator) else { continue }
                let lines = String(decoding: raw[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                guard lines.first?.hasPrefix("HTTP/1.1 \(status) ") == true else { throw Failure("HTTP 状态不符") }
                let prefix = "Content-Length: "
                guard let header = lines.first(where: { $0.hasPrefix(prefix) }),
                      let count = Int(header.dropFirst(prefix.count)), count >= 0 else { throw Failure("缺少有效回复长度") }
                bodyStart = split.upperBound
                length = count
            }
            let actual = raw.count - bodyStart
            guard actual <= length else { throw Failure("回复超出声明长度") }
            if actual == length { return Data(raw[bodyStart...]) }
        }
    }
}

@main
private enum DriveIntegration {
    private struct Entry: Decodable { let id: UUID; let name: String; let size: Int }

    static func main() async {
        do {
            try await run()
            print("无线 U 盘本机回环通过。已核对选取副本、页面、权限、多段双向字节、确认时序和停止行为。")
        } catch let failure as Failure {
            print("无线 U 盘回环失败。\(failure.step)")
            exit(1)
        } catch {
            // Do not emit framework diagnostics, file names, endpoints or credentials.
            print("无线 U 盘回环失败。无法处理临时样本或文件列表。")
            exit(1)
        }
    }

    private static func run() async throws {
        let host = local.rawValue.map { String($0) }.joined(separator: ".")
        let binding = DriveServer.Binding(parameters: localTCP(), host: host) { $0 == local.rawValue }
        // Each payload exceeds the server's 128 KiB chunk size several times.
        let outbound = Data((0..<(4 * 128 * 1024 + 37)).map { UInt8(truncatingIfNeeded: $0 ^ ($0 >> 9)) })
        let inbound = Data(outbound.reversed()) + Data([0, 255, 10, 13])
        // Simulate a short-lived provider URL, including its release as
        // soon as the delegate returns. Only the private copy is sent.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let source = scratch.appendingPathComponent("本地样本.bin")
        try outbound.write(to: source)
        let items = ImportItem.documents([source], format: .drive)
        try FileManager.default.removeItem(at: source)
        let batch = await DriveImportBatch.prepare(items, existing: []) { _, _ in }
        guard let file = batch.files.first, batch.issue == nil, file.name == "本地样本.bin",
              file.size == outbound.count else { throw Failure("文件导入失败") }

        let events = Mailbox<DriveServer.Event>()
        let server = DriveServer(files: [file], testing: binding, notify: events.put)
        server.start()
        defer { server.stop() }
        guard case let .listening(address)? = events.take(), let url = URL(string: address),
              url.scheme == "http", url.host == host, let number = url.port, let raw = UInt16(exactly: number),
              raw > 0, let port = NWEndpoint.Port(rawValue: raw) else { throw Failure("本机回环监听未就绪") }
        let authority = "\(host):\(number)"

        func get(_ path: String, status: Int = 200, authorized: Bool = true) throws -> Data {
            let client = Client(port: port)
            var fields = ["GET \(path) HTTP/1.1", "Host: \(authority)"]
            if path != "/" { fields.append("X-Drive-Pin: " + (authorized ? server.pin : "invalid")) }
            try client.send(Data((fields.joined(separator: "\r\n") + "\r\n\r\n").utf8))
            return try client.response(status: status)
        }

        func put(_ data: Data) throws -> Client {
            let client = Client(port: port)
            let fields = ["PUT /inbox HTTP/1.1", "Host: \(authority)", "Origin: http://\(authority)",
                          "X-Drive-Pin: \(server.pin)", "Content-Type: application/octet-stream",
                          "X-File-Name: incoming%20sample.bin", "Content-Length: \(data.count)"]
            try client.send(Data((fields.joined(separator: "\r\n") + "\r\n\r\n").utf8))
            let chunk = 48 * 1024 + 5
            for start in stride(from: 0, to: data.count, by: chunk) {
                try client.send(data.subdata(in: start..<min(start + chunk, data.count)))
            }
            return client
        }

        guard try get("/") == Data(drivePortal.utf8) else { throw Failure("网页内容不一致") }
        let path = "/files/\(file.id.uuidString)"
        guard try get(path, status: 403, authorized: false).isEmpty else { throw Failure("未授权请求收到文件") }
        let entries = try JSONDecoder().decode([Entry].self, from: get("/files"))
        guard entries.count == 1, let entry = entries.first, entry.id == file.id, entry.name == file.name,
              entry.size == outbound.count else { throw Failure("共享列表不符") }

        let upload = try put(inbound)
        guard case let .received(received, confirm)? = events.take(),
              received.name == "incoming sample.bin", received.size == inbound.count,
              try Data(contentsOf: received.url) == inbound else { throw Failure("多段上传内容不一致") }
        // Keep the upload unconfirmed while a separate request exercises the same server queue.
        guard try get(path) == outbound else { throw Failure("多段下载内容不一致") }
        try upload.assertPending()
        confirm()
        guard try upload.response(status: 201).isEmpty else { throw Failure("确认后回复内容不符") }

        let interrupted = try put(Data([42, 13, 10]))
        guard case let .received(_, lateConfirm)? = events.take() else { throw Failure("未收到待确认样本") }
        server.stop()
        lateConfirm()
        try interrupted.assertClosedWithoutReply()
    }
}
#endif
