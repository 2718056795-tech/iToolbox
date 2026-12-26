import Darwin
import Foundation
import Network

private extension DriveSubnet {
    static func wifi() -> DriveSubnet? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return nil }
        defer { freeifaddrs(head) }
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        while let item = cursor?.pointee {
            cursor = item.ifa_next
            guard String(cString: item.ifa_name) == "en0",
                  let addr = item.ifa_addr, let netmask = item.ifa_netmask,
                  Int32(addr.pointee.sa_family) == AF_INET else { continue }
            func bytes(_ ptr: UnsafeMutablePointer<sockaddr>) -> Data {
                ptr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { socket in
                    withUnsafeBytes(of: socket.pointee.sin_addr.s_addr) { Data($0) }
                }
            }
            return DriveSubnet(address: bytes(addr), mask: bytes(netmask))
        }
        return nil
    }
}

/// The listener, connections and all file I/O run serially off the main thread.
final class DriveServer {
    struct Binding {
        let parameters: NWParameters
        let host: String
        let admits: (Data) -> Bool

        fileprivate static func wifi() -> Binding? {
            guard let subnet = DriveSubnet.wifi() else { return nil }
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .wifi
            return Binding(parameters: parameters, host: subnet.host) { address in
                subnet.contains(address) && DriveSubnet.wifi()?.address == subnet.address
            }
        }
    }

    enum Event {
        case listening(String)
        case received(DriveFile, confirm: () -> Void)
        case ended(String, offersSettings: Bool = false)
    }

    let pin = String(format: "%08d", Int.random(in: 0..<100_000_000))
    let deadline = Date().addingTimeInterval(600)
    fileprivate let queue = DispatchQueue(label: "iToolbox.Drive")
    fileprivate let files: [DriveFile]
    fileprivate private(set) var authority = ""
    private let notify: (Event) -> Void
    private let bind: () -> Binding?
    private var listener: NWListener?
    private var peers: [UUID: DrivePeer] = [:]
    private var failures = 0
    private var uploads = 0
    private var bytes = 0

    init(files: [DriveFile], notify: @escaping (Event) -> Void) {
        self.files = files
        self.notify = notify
        self.bind = Binding.wifi
    }

    #if os(macOS) && ITB_DRIVE_TEST
    // Only the separately compiled loopback integration test can supply a binding.
    init(files: [DriveFile], testing binding: Binding, notify: @escaping (Event) -> Void) {
        self.files = files
        self.notify = notify
        self.bind = { binding }
    }
    #endif

    deinit {
        listener?.cancel()
        for peer in peers.values { peer.close() }
    }

    func start() {
        queue.async { [weak self] in self?.listen() }
    }

    func stop() {
        queue.async { self.finish() }
    }

    private func listen() {
        guard let binding = bind() else {
            notify(.ended("请先连接有 IPv4 地址的无线局域网。"))
            return
        }
        do {
            let service = try NWListener(using: binding.parameters, on: .any)
            listener = service
            service.stateUpdateHandler = { [weak self] state in
                guard let self, self.listener != nil else { return }
                switch state {
                case .ready:
                    guard let port = self.listener?.port else { return }
                    self.authority = "\(binding.host):\(port.rawValue)"
                    self.notify(.listening("http://\(self.authority)"))
                case .failed(let error):
                    self.finish()
                    self.notify(self.startupFailure(error, message: "无法监听。"))
                default: break
                }
            }
            service.newConnectionHandler = { [weak self] connection in
                guard let self, self.listener != nil, self.peers.count < 8,
                      case .hostPort(.ipv4(let address), _) = connection.endpoint,
                      binding.admits(address.rawValue) else {
                    connection.cancel()
                    return
                }
                let peer = DrivePeer(connection: connection, server: self)
                self.peers[peer.id] = peer
                peer.start()
            }
            service.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 20) { [weak self] in
                if self?.authority.isEmpty == true {
                    self?.finish("启动超时。请确认 Wi-Fi 仍已连接，也可检查本地网络权限后重试。", offersSettings: true)
                }
            }
            queue.asyncAfter(deadline: .now() + 600) { [weak self] in
                self?.finish("10 分钟已到，会话已停止。")
            }
        } catch {
            notify(startupFailure(error, message: "无法开启会话。"))
        }
    }

    private func startupFailure(_ error: Error, message: String) -> Event {
        if let networkError = error as? NWError, case .posix(let code) = networkError {
            switch code {
            case .EACCES, .EPERM:
                return .ended(message + "系统拒绝了监听请求。请检查本地网络权限或安装环境。", offersSettings: true)
            case .ENETDOWN, .ENETUNREACH, .EADDRNOTAVAIL:
                return .ended(message + "请确认手机仍连接有 IPv4 地址的 Wi-Fi，然后重试。")
            case .EADDRINUSE:
                return .ended(message + "监听端口暂时不可用，请稍后重试。")
            default:
                break
            }
        }
        return .ended(message + "请确认 Wi-Fi 仍已连接，然后重试。")
    }

    private func finish(_ message: String? = nil, offersSettings: Bool = false) {
        guard listener != nil else { return }
        listener?.cancel()
        listener = nil
        for peer in Array(peers.values) { peer.close() }
        if let message { notify(.ended(message, offersSettings: offersSettings)) }
    }

    fileprivate func remove(_ id: UUID) { peers[id] = nil }

    fileprivate func badPIN() {
        failures += 1
        if failures >= 8 { finish("访问码错误次数过多，会话已停止。") }
    }

    // Failed uploads also consume the session limit, bounding temporary disk use.
    fileprivate func reserve(_ size: Int) -> Bool {
        guard uploads < DriveRequest.countLimit, bytes + size <= DriveRequest.totalLimit else { return false }
        uploads += 1
        bytes += size
        return true
    }

    fileprivate func accept(_ file: DriveFile, confirm: @escaping @Sendable () -> Void) {
        // A stop on the main thread may invalidate this session before delivery.
        // Only an item actually inserted into the phone's inbox gets HTTP 201.
        let deliveryQueue = queue
        notify(.received(file, confirm: { deliveryQueue.async(execute: confirm) }))
    }
}

private final class DrivePeer {
    let id = UUID()
    private let connection: NWConnection
    private weak var server: DriveServer?
    private var buffer = Data()
    private var upload: DriveUpload?
    private var stream: FileHandle?
    private var remaining = 0

    init(connection: NWConnection, server: DriveServer) {
        self.connection = connection
        self.server = server
    }

    func start() {
        guard let queue = server?.queue else { return }
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.close() }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 120) { [weak self] in self?.close() }
        receive()
    }

    func close() {
        connection.cancel()
        upload = nil
        try? stream?.close()
        stream = nil
        server?.remove(id)
        server = nil
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) { [weak self] data, _, done, error in
            guard let self, self.server != nil else { return }
            guard error == nil, let data, !data.isEmpty else { self.close(); return }
            do {
                if self.upload != nil {
                    try self.write(data, done: done)
                    return
                }
                self.buffer.append(data)
                guard let split = self.buffer.range(of: Data("\r\n\r\n".utf8)) else {
                    if done || self.buffer.count > DriveRequest.headerLimit { self.close() }
                    else { self.receive() }
                    return
                }
                try self.route(split: split, done: done)
            } catch DriveRequest.Failure.badPIN {
                self.server?.badPIN()
                if self.server != nil { self.respond("403 Forbidden") }
            } catch DriveRequest.Failure.tooLarge {
                self.respond("413 Payload Too Large")
            } catch is DriveRequest.Failure {
                self.respond("400 Bad Request")
            } catch {
                self.respond("500 Internal Server Error")
            }
        }
    }

    private func route(split: Range<Int>, done: Bool) throws {
        guard let server else { return }
        let request = try DriveRequest.parse(buffer[..<split.lowerBound], authority: server.authority, pin: server.pin)
        let body = buffer[split.upperBound...]
        if case let .upload(name, size) = request {
            guard server.reserve(size) else { throw DriveRequest.Failure.tooLarge }
            upload = try DriveUpload(file: DriveFile(name: name, size: size))
            try write(body, done: done)
            return
        }
        guard body.isEmpty else { throw DriveRequest.Failure.invalid }
        switch request {
        case .portal:
            respond("200 OK", type: "text/html; charset=utf-8", data: Data(drivePortal.utf8))
        case .list:
            struct Entry: Encodable { let id: UUID; let name: String; let size: Int }
            let entries = server.files.map { Entry(id: $0.id, name: $0.name, size: $0.size) }
            respond("200 OK", type: "application/json", data: try JSONEncoder().encode(entries))
        case .download(let key):
            guard let file = server.files.first(where: { $0.id == key }) else { respond("404 Not Found"); return }
            stream = try FileHandle(forReadingFrom: file.url)
            remaining = file.size
            respond("200 OK", length: file.size)
        case .upload: break
        }
    }

    private func write(_ data: Data, done: Bool) throws {
        guard let upload else { throw DriveRequest.Failure.invalid }
        if let file = try upload.append(data) {
            self.upload = nil
            server?.accept(file) { [weak self] in
                guard let self, self.server != nil else { return }
                self.respond("201 Created")
            }
        } else if done {
            close()
        } else {
            receive()
        }
    }

    private func respond(_ status: String, type: String = "application/octet-stream",
                         data: Data = Data(), length: Int? = nil) {
        let headers = [
            "HTTP/1.1 \(status)", "Content-Type: \(type)", "Content-Length: \(length ?? data.count)",
            "Connection: close", "Cache-Control: no-store", "X-Content-Type-Options: nosniff",
            "Referrer-Policy: no-referrer", "X-Frame-Options: DENY",
            "Content-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; form-action 'none'; frame-ancestors 'none'; base-uri 'none'"
        ].joined(separator: "\r\n") + "\r\n\r\n"
        send(Data(headers.utf8) + data, more: length != nil)
    }

    private func send(_ data: Data, more: Bool) {
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            guard error == nil, more, self.remaining > 0, let reader = self.stream else { self.close(); return }
            do {
                guard let chunk = try reader.read(upToCount: min(self.remaining, 128 * 1024)),
                      !chunk.isEmpty else { self.close(); return }
                self.remaining -= chunk.count
                self.send(chunk, more: self.remaining > 0)
            } catch {
                self.close()
            }
        })
    }
}
