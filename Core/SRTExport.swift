import Foundation

/// Serialize original timed cues only. No title, note edits, source links or
/// generated summary are copied into the subtitle stream.
enum SRTExport {
    static func write(_ cues: [NoteCue], title: String, into folder: URL) async throws -> URL {
        try Task.checkCancellation()
        guard folder.isFileURL else { throw ImportFailure.writing }
        let text = try render(cues)
        try Task.checkCancellation()
        return try NoteExportFile.write(text, title: title, into: folder, format: .srt)
    }

    private static func render(_ cues: [NoteCue]) throws -> String {
        guard cues.count <= TimelineNotes.cueLimit else { throw Failure("一次最多导出 2 万条字幕。") }
        let invalidTime = Failure("字幕时间无效，请检查起止时间和顺序。")
        let tooLarge = Failure("导出的字幕不能超过 4 MiB 或 16 万行，请拆分后重试。")
        let maximum = milliseconds(TimelineNotes.maxTime)
        var sourceBytes = 0
        var lineCount = 1
        var entries: [(start: Int, end: Int?, body: String)] = []
        for cue in cues {
            try Task.checkCancellation()
            guard (0..<TimelineNotes.maxTime).contains(cue.start) else { throw invalidTime }
            // Round only after adding the original track's offset. A positive
            // sub-millisecond interval must not turn into a zero-length cue.
            let start = min(milliseconds(cue.start), maximum - 1)
            var end: Int?
            if let time = cue.end {
                guard time > cue.start, time <= TimelineNotes.maxTime else { throw invalidTime }
                end = max(start + 1, milliseconds(time))
            }
            guard cue.text.utf8.count <= TimelineNotes.byteLimit - sourceBytes else { throw tooLarge }
            sourceBytes += cue.text.utf8.count
            guard !cue.text.utf8.contains(0) else { throw Failure("字幕包含无效字符，无法导出。") }
            // Empty lines delimit SRT blocks. Keep intentional line breaks but
            // remove whitespace-only lines that would terminate a cue early.
            let lines = cue.text.split(maxSplits: TimelineNotes.lineLimit, whereSeparator: \.isNewline)
            guard lines.count <= TimelineNotes.lineLimit else { throw tooLarge }
            let body = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !body.isEmpty else { continue }
            lineCount += body.count + 3
            guard lineCount <= TimelineNotes.lineLimit else { throw tooLarge }
            entries.append((start, end, body.joined(separator: "\n")))
        }
        guard !entries.isEmpty else { throw Failure("没有可导出的字幕，请先导入字幕或完成转写。") }
        // Stable sort keeps speakers with the same start in source order.
        entries.sort { $0.start < $1.start }
        var output = ""
        var next = 0
        for (index, entry) in entries.enumerated() {
            try Task.checkCancellation()
            while next < entries.count && entries[next].start <= entry.start { next += 1 }
            // Never clip a known end, even where speakers overlap. Estimate
            // only missing ends, capped at three seconds or the next start.
            let limit = next < entries.count ? entries[next].start : maximum
            let end = entry.end ?? min(entry.start + 3000, limit)
            let timing = "\(clock(entry.start)) --> \(clock(end))"
            // An original spoken "<b>" must remain visible, not become markup.
            let literal = entry.body.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            let block = "\(index + 1)\n\(timing)\n\(literal)\n\n"
            guard block.utf8.count <= TimelineNotes.byteLimit - output.utf8.count else { throw tooLarge }
            output += block
        }
        return output
    }

    private static func milliseconds(_ seconds: TimeInterval) -> Int {
        Int((seconds * 1000).rounded())
    }

    private static func clock(_ ms: Int) -> String {
        String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60,
               ms / 1000 % 60, ms % 1000)
    }

    private typealias Failure = DocumentMarkdown.Failure
}
