import Foundation

/// Apple returns translations(from:) in request order. Commit only a complete
/// batch, so retries use the correct original intervals, even for repeated cues.
struct BilingualSubtitles {
    private(set) var cues: [NoteCue] = []
    private var bytes = 0

    func next(in original: [NoteCue]) throws -> ArraySlice<NoteCue> {
        try Task.checkCancellation()
        let start = cues.count
        guard start <= original.count, original.count <= TimelineNotes.cueLimit else {
            throw DocumentMarkdown.Failure("字幕数量有变，请重新打开字幕。")
        }
        var end = start
        var remaining = 8192
        while end < min(start + 12, original.count) {
            let size = original[end].text.utf8.count
            guard size <= remaining else { break }
            remaining -= size
            end += 1
        }
        if start == end && end < original.count {
            throw DocumentMarkdown.Failure("第 \(start + 1) 条字幕超过 8 KiB，请拆短后重试。")
        }
        return original[start..<end]
    }

    mutating func append(_ translations: [String], for batch: ArraySlice<NoteCue>) throws {
        try Task.checkCancellation()
        let invalid = DocumentMarkdown.Failure("系统未返回完整译文，请确认原文语言后重试。")
        guard !batch.isEmpty, batch.startIndex == cues.count, batch.count == translations.count else { throw invalid }
        var total = bytes
        var combined: [NoteCue] = []
        for (source, translated) in zip(batch, translations) {
            let target = translated.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !target.isEmpty, !target.utf8.contains(0) else { throw invalid }
            total += source.text.utf8.count + 1 + target.utf8.count
            guard total <= TimelineNotes.byteLimit else {
                throw DocumentMarkdown.Failure("双语字幕超过 4 MiB，请拆分原字幕后重试。")
            }
            combined.append(NoteCue(start: source.start, end: source.end, text: source.text + "\n" + target))
        }
        cues.append(contentsOf: combined)
        bytes = total
    }

    static func timestamp(_ time: TimeInterval) -> String {
        let ms = Int((time * 1000).rounded())
        return String(format: "%02d:%02d:%02d.%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }
}
