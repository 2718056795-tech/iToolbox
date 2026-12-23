import Foundation

/// Keep the chosen length as the handle moves near the end of the video.
/// Moving back to an earlier point restores the requested length.
struct GIFTrim: Sendable {
    let total: Double
    private(set) var start = 0.0
    private var requested: Double
    private(set) var fps = 10
    private(set) var previewEnd = false

    init(seconds: Double) throws {
        let initial = min(5, seconds)
        _ = try VideoGIF(videoDuration: seconds, start: 0, duration: initial, fps: 10)
        total = seconds
        requested = initial
    }

    var startLimit: Double { max(0, total - 0.1) }
    var lengthLimit: Double { min(VideoGIF.maximumDuration, total - start) }
    var length: Double { min(requested, lengthLimit) }
    var end: Double { start + length }

    func plan() throws -> VideoGIF {
        try VideoGIF(videoDuration: total, start: start, duration: length, fps: fps)
    }

    mutating func moveStart(_ value: Double) {
        guard value.isFinite else { return }
        start = max(0, min(startLimit, value))
        previewEnd = false
    }

    mutating func resize(_ value: Double) {
        guard value.isFinite else { return }
        requested = min(lengthLimit, max(0.1, value))
        previewEnd = true
    }

    mutating func setRate(_ value: Int) {
        if VideoGIF.frameRates.contains(value) { fps = value }
    }

    static func timestamp(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int64.max) / 1000 else { return "—" }
        let ticks = Int64((seconds * 100).rounded())
        let minutes = ticks / 6_000
        let prefix = minutes >= 60 ? String(format: "%lld:%02lld", minutes / 60, minutes % 60)
                                   : String(format: "%02lld", minutes)
        return prefix + String(format: ":%02lld.%02lld", (ticks / 100) % 60, ticks % 100)
    }

    /// Allow an exact seek in long recordings where one physical point on
    /// a slider can represent many seconds. Reject ambiguous clocks.
    static func parse(_ time: String) -> Double? {
        let parts = time.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "：", with: ":").replacingOccurrences(of: ",", with: ".")
            .components(separatedBy: ":")
        guard (1...3).contains(parts.count) else { return nil }
        var seconds = 0.0
        for (index, part) in parts.enumerated() {
            let decimal = part.components(separatedBy: ".")
            guard decimal.count == 1 || (index == parts.count - 1 && decimal.count == 2),
                  decimal.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy({ (48...57).contains($0) }) }),
                  let number = Double(part), number.isFinite, index == 0 || number < 60 else { return nil }
            seconds = seconds * 60 + number
        }
        return seconds.isFinite ? seconds : nil
    }
}
