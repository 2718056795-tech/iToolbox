// Adapted from MiniWatts/Core/Model/PathResistance.swift, Apache-2.0.
// Copyright 2026 ZhaoHe Studio. See the bundled MiniWatts NOTICE and LICENSE.
// iToolbox changes: streaming centered moments, value semantics, no serial
// numbers, explicit contract checks and immediate invalidation on gaps.
import Foundation

/// Resistance of the entire path, including the source, contacts and phone.
struct PathEstimate: Hashable, Sendable {
    let milliohms: Double
    let sampleCount: Int
    let currentSpread: Double
    let fitQuality: Double
}

struct PathResistanceMeter {
    private struct Path: Equatable {
        let adapterKey: String?
        let name: String?
        let manufacturer: String?
        let model: String?
        let selected: PowerProfile?
        let contract: PowerProfile
    }

    private var path: Path?
    private var lastTime: Date?
    private var lastPair: (volts: Double, amps: Double)?
    private var settling = 5
    private var count = 0
    private var minI = Double.infinity
    private var maxI = -Double.infinity
    private var meanI = 0.0
    private var meanV = 0.0
    private var ii = 0.0
    private var iv = 0.0
    private var vv = 0.0

    private(set) var estimate: PathEstimate?

    mutating func reset() {
        self = PathResistanceMeter()
    }

    mutating func record(_ reading: PowerReading, at date: Date) {
        guard reading.externalConnected == true, reading.connection == "有线",
              let contract = reading.contract, reading.watts != nil,
              let volts = reading.volts, let amps = reading.amps else {
            reset()
            return
        }

        let next = Path(adapterKey: reading.adapterKey, name: reading.deviceName,
                        manufacturer: reading.manufacturer, model: reading.model,
                        selected: reading.selected, contract: contract)
        let dt = lastTime.map { date.timeIntervalSince($0) } ?? 0
        if path != next || dt <= 0 || dt > 3 {
            reset()
            path = next
        }
        lastTime = date
        guard settling == 0 else {
            settling -= 1
            return
        }
        guard amps >= 0.15 else {
            lastPair = nil
            estimate = nil
            return
        }
        // The client can poll the same HID event twice.
        if let lastPair, lastPair.volts == volts, lastPair.amps == amps { return }
        lastPair = (volts, amps)

        // Ordinary least squares, V = a + b I. Update centered sums online
        // to avoid subtracting nearly equal raw sums over a long session.
        count += 1
        minI = min(minI, amps)
        maxI = max(maxI, amps)
        let di = amps - meanI
        let dv = volts - meanV
        meanI += di / Double(count)
        meanV += dv / Double(count)
        ii += di * (amps - meanI)
        iv += di * (volts - meanV)
        vv += dv * (volts - meanV)
        estimate = fit()
    }

    private func fit() -> PathEstimate? {
        let spread = maxI - minI
        guard count >= 24, spread >= 0.25, ii > 0, vv > 0, iv < 0 else { return nil }
        let milliohms = -1000 * iv / ii
        guard (1...5000).contains(milliohms) else { return nil }
        let rSquared = iv * iv / (ii * vv)
        return PathEstimate(milliohms: milliohms, sampleCount: count, currentSpread: spread,
                            fitQuality: min(max(rSquared, 0), 1))
    }
}
