import Foundation

struct SpeechPartFailure: LocalizedError, Sendable {
    let errorDescription: String?
    let recovered: [NoteCue]
    let stop: Bool

    init(_ message: String, recovered: [NoteCue] = [], stop: Bool = false) {
        errorDescription = message
        self.recovered = recovered
        self.stop = stop
    }
}

/// Keep each attempt's confirmed text separate from its completion status.
/// A silent success is complete, while a partial transcript may still need retrying.
struct SpeechBatch: Sendable {
    struct Part: Hashable, Sendable {
        let index: Int
        let start: Double
        let duration: Double
    }

    let parts: [Part]
    private var completed = Set<Int>()
    private var transcripts = [Int: [NoteCue]]()
    private var retryStart = 0
    private(set) var lastIssue: String?

    init(start: Double, duration: Double) throws {
        guard start.isFinite, start >= 0, duration.isFinite, duration > 0,
              start + duration > start, start + duration < Double(Int.max) else {
            throw SpeechPartFailure("音轨没有有效的起始时间或时长。")
        }
        guard duration <= 1800 else {
            throw SpeechPartFailure("本机转写支持 30 分钟以内的音视频，请先裁剪或导入字幕。")
        }
        let count = max(1, Int(ceil(duration / 45)))
        let length = duration / Double(count)
        parts = (0..<count).map {
            Part(index: $0, start: start + Double($0) * length, duration: length)
        }
    }

    var pending: [Part] { parts.filter { !completed.contains($0.index) } }
    var cues: [NoteCue] { parts.flatMap { transcripts[$0.index] ?? [] } }

    var missingTimes: String {
        func clock(_ time: Double, _ rule: FloatingPointRoundingRule) -> String {
            // Equal splits can leave an integral endpoint a few ULPs high or low.
            let nearest = time.rounded()
            let seconds = Int(abs(time - nearest) <= 4 * time.ulp ? nearest : time.rounded(rule))
            let hours = seconds >= 3600 ? String(format: "%02lld:", Int64(seconds / 3600)) : ""
            return hours + String(format: "%02d:%02d", seconds / 60 % 60, seconds % 60)
        }
        var ranges = [String]()
        var first: Part?
        for part in pending {
            if first == nil { first = part }
            guard part.index == parts.count - 1 || completed.contains(part.index + 1) else { continue }
            if let first {
                ranges.append(clock(first.start, .down) + "–" + clock(part.start + part.duration, .up))
            }
            first = nil
            if ranges.count == 3 { break }
        }
        return ranges.joined(separator: "、")
    }

    /// A fallback engine may split the same words at different times.
    /// Keep a single, more complete transcription for this part.
    static func bestPartial(_ original: [NoteCue], _ retry: [NoteCue]) -> [NoteCue] {
        func score(_ items: [NoteCue]) -> (Int, Int) {
            (items.reduce(0) { $0 + $1.text.count }, items.count)
        }
        return score(retry) > score(original) ? retry : original
    }

    func processing(progress: Progress,
                    recognize: (Part, Progress) async throws -> [NoteCue]) async throws -> SpeechBatch {
        func checkCancellation(_ child: Progress? = nil) throws {
            try Task.checkCancellation()
            if progress.isCancelled || child?.isCancelled == true { throw CancellationError() }
        }
        try checkCancellation()
        // A damaged span must not block every later part on each retry.
        // Rotate the work queue only. Public ranges and cues stay chronological.
        let outstanding = pending
        let pivot = outstanding.firstIndex { $0.index >= retryStart } ?? 0
        let remaining = outstanding[pivot...] + outstanding[..<pivot]
        progress.totalUnitCount = Int64(max(remaining.count, 1))
        progress.completedUnitCount = remaining.isEmpty ? 1 : 0
        var next = self
        next.lastIssue = nil
        next.retryStart = 0
        var failures = 0
        for part in remaining {
            try checkCancellation()
            let child = Progress.discreteProgress(totalUnitCount: 1)
            progress.addChild(child, withPendingUnitCount: 1)
            var stop = false
            do {
                let output = try await recognize(part, child)
                try checkCancellation(child)
                if output.isEmpty, next.transcripts[part.index]?.isEmpty == false {
                    throw SpeechPartFailure("重试时未识别到此前确认的语音，已保留原有文字。")
                }
                next.transcripts[part.index] = output
                next.completed.insert(part.index)
                failures = 0
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try checkCancellation(child)
                next.lastIssue = error.localizedDescription
                failures += 1
                if let failure = error as? SpeechPartFailure {
                    next.transcripts[part.index] = Self.bestPartial(next.transcripts[part.index] ?? [], failure.recovered)
                    stop = failure.stop
                }
            }
            if child.totalUnitCount <= 0 { child.totalUnitCount = 1 }
            child.completedUnitCount = child.totalUnitCount
            if stop { break }
            if failures >= 3 {
                next.retryStart = part.index + 1
                break
            }
        }
        try checkCancellation()
        return next
    }
}
