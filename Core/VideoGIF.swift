import Foundation

/// All times are relative to the first video frame, excluding any audio-only lead or tail.
struct VideoGIF: Sendable {
    static let frameRates = [6, 10, 15]
    static let maximumDuration = 12.0
    static let minimumDuration = 0.04
    static let timescale: Int32 = 60_000

    struct Frame: Sendable {
        let time: Double
        let ticks: Int
        var delay: Double { Double(ticks) / 100 }
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    let start: Double
    let duration: Double
    let fps: Int
    let maxEdge: Int
    let frames: [Frame]
    var frameCount: Int { frames.count }

    init(videoDuration: Double, start: Double, duration: Double, fps: Int) throws {
        guard Self.frameRates.contains(fps) else { throw Failure("请选择 6、10 或 15 帧/秒。") }
        guard Self.valid(videoDuration), start.isFinite, start >= 0, start < videoDuration else {
            throw Failure("请选择视频画面范围内的起点。")
        }
        guard duration.isFinite, duration > 0, duration <= Self.maximumDuration else {
            throw Failure("请选择不超过 12 秒的视频片段。")
        }
        let length = min(duration, videoDuration - start)
        // Most GIF players clamp delays below 2 centiseconds. An animation
        // needs at least two frames. Allow for a subtraction at the very end.
        guard length + 1e-9 >= Self.minimumDuration else {
            throw Failure("剩余画面太短，请将起点往前移动，至少保留 0.04 秒。")
        }
        let count = max(2, Int((length * Double(fps)).rounded()))
        self.init(start: start, duration: length, fps: fps, count: count)
    }

    /// Live Photos and downloaded animated clips keep their original full-length,
    /// up-to-80-frame behavior. The editor's 12-second limit does not apply.
    static func fullLength(_ duration: Double) throws -> Self {
        guard valid(duration), duration <= 80 * 655.35 else {
            throw Failure("时长超出 GIF 的帧间隔范围。")
        }
        let count = Int(max(duration < minimumDuration ? 1 : 2, min(80, (duration * 10).rounded())))
        return Self(start: 0, duration: duration, fps: 10, count: count)
    }

    static func previewTime(_ time: Double, videoDuration: Double) throws -> Double {
        guard valid(videoDuration), time.isFinite, time >= 0 else { throw Failure("无法读取视频预览时间。") }
        // An AVFoundation time range excludes its end. Avoid rounding onto it.
        return min(time, max(0, videoDuration - 1 / Double(timescale)))
    }

    private static func valid(_ seconds: Double) -> Bool {
        seconds.isFinite && seconds > 0 && seconds < Double(Int64.max) / Double(timescale)
    }

    private init(start: Double, duration: Double, fps: Int, count: Int) {
        self.start = start
        self.duration = duration
        self.fps = fps
        // Bound total decoded area to 16 MP even if ImageIO retains every frame.
        maxEdge = min(720, Int(sqrt(16_000_000 / Double(count))))
        var previous = 0
        frames = (0..<count).map { index in
            let time = start + duration * Double(index) / Double(count)
            // GIF uses centiseconds. Round the cumulative timeline so fractional
            // frame periods (notably 1/15 s) never accumulate timing drift.
            let next = Int((duration * 100 * Double(index + 1) / Double(count)).rounded())
            defer { previous = next }
            return Frame(time: time, ticks: max(2, next - previous))
        }
    }
}
