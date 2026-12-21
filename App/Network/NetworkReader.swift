import Darwin
import Foundation
import Network

/// Based on the approach in SystemInfoKit (Apache-2.0, Takuto Nakamura).
/// Keep AF_LINK samples keyed per physical interface until after differencing.
@MainActor
final class NetworkReader {
    private let path = NWPathMonitor()
    private var meter = NetworkMeter()
    private var reachable = false

    init() {
        path.pathUpdateHandler = { [weak self] update in
            let online = update.status == .satisfied
            Task { @MainActor in
                self?.reachable = online
                self?.reset()
            }
        }
        path.start(queue: .main)
    }

    deinit { path.cancel() }

    func reset() { meter.reset() }

    func sample() -> NetworkRate? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard reachable, getifaddrs(&head) == 0, let head else {
            reset()
            return nil
        }
        defer { freeifaddrs(head) }
        var counters = [String: NetworkCounter]()
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        while let item = cursor?.pointee {
            cursor = item.ifa_next
            guard item.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  item.ifa_flags & UInt32(IFF_UP) != 0,
                  let data = item.ifa_data, let name = item.ifa_name else { continue }
            let key = String(cString: name)
            guard NetworkCounter.accepts(key) else { continue }
            let info = data.assumingMemoryBound(to: if_data.self).pointee
            let seconds = UInt64(truncatingIfNeeded: info.ifi_lastchange.tv_sec)
            let micros = UInt64(truncatingIfNeeded: info.ifi_lastchange.tv_usec)
            let generation = (seconds << 32) | micros
            counters[key] = NetworkCounter(info.ifi_ibytes, info.ifi_obytes, generation: generation)
        }
        return meter.read(counters, at: ProcessInfo.processInfo.systemUptime)
    }
}
