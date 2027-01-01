import Foundation

struct BLEScanBuffer {
    struct Reading: Identifiable, Equatable {
        let time: Date
        let rssi: Int
        let segment: Int
        var id: Int { Int(time.timeIntervalSince1970) }
    }

    struct Device: Identifiable, Equatable {
        let id: UUID
        let number: Int
        var name = "未命名设备"
        var samples: [Reading] = []

        mutating func record(_ rssi: Int, at time: Date) {
            let previous = samples.last
            let gap = previous.map { time.timeIntervalSince($0.time) > 5 } ?? false
            let segment = (previous?.segment ?? 0) + (gap ? 1 : 0)
            let point = Reading(time: time, rssi: rssi, segment: segment)
            if previous?.id == point.id { samples.removeLast() }
            samples.append(point)
            if samples.count > 60 { samples.removeFirst() }
        }
    }

    struct Snapshot: Equatable {
        var devices: [Device] = []
        var isTruncated = false
    }

    private var indices: [UUID: Int] = [:]
    private var current = Snapshot()
    private var published = Snapshot()
    private var pending = false

    mutating func receive(id: UUID, name: @autoclosure () -> String?, rssi: Int,
                          at time: @autoclosure () -> Date) {
        // Append in discovery order. Only retained devices get an index.
        let index = indices[id] ?? indices.count
        guard index < 200 else {
            if !current.isTruncated {
                current.isTruncated = true
                pending = true
            }
            return
        }
        if index == indices.count {
            indices[id] = index
            current.devices.append(Device(id: id, number: index + 1))
            pending = true
        }
        if let name = name(), !name.isEmpty, name != current.devices[index].name {
            current.devices[index].name = name
            pending = true
        }
        // Core Bluetooth returns 127 when signal strength is unavailable.
        guard (-127...20).contains(rssi) else { return }
        current.devices[index].record(rssi, at: time())
        pending = true
    }

    // The timer and stop drain the same pending frame. A change can also
    // revert before either one runs, for example a short-lived device name.
    mutating func takeSnapshot() -> Snapshot? {
        guard pending else { return nil }
        pending = false
        guard current != published else { return nil }
        published = current
        return current
    }

    mutating func reset() {
        indices.removeAll()
        current = Snapshot()
        pending = !published.devices.isEmpty
    }
}
