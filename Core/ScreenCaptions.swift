import Foundation

/// Keep timestamps in the original movie timeline even when the audio starts
/// earlier. Each sample owns its half-second window, clipped to the last frame.
struct ScreenCaptions {
    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    struct Window: Equatable {
        let start: Double
        let end: Double
        var midpoint: Double { (start + end) / 2 }
    }

    static let maximumDuration: Double = 30 * 60
    static let step = 0.5

    static func windows(start: Double, end: Double) throws -> [Window] {
        guard start.isFinite, end.isFinite, start >= 0, end - start >= 0.001 else {
            throw Failure("无法读取视频时长，请检查文件是否完整。")
        }
        guard end <= maximumDuration else {
            throw Failure("画面字幕识别支持 30 分钟以内的视频，请截取后再试。")
        }
        // Avoid requesting an extra image at the exclusive end when two
        // independently rounded track timestamps differ by less than 1 ms.
        let count = max(1, Int(ceil((end - start - 0.001) / step)))
        return (0..<count).map { index in
            Window(start: start + Double(index) * step,
                   end: index + 1 == count ? end : start + Double(index + 1) * step)
        }
    }

    struct Line {
        let text: String
        /// Vision coordinates, origin at bottom left.
        let box: CGRect
    }

    /// Vision can split English words and mixed-language runs into multiple
    /// observations on the same baseline. Preserve intentional line breaks.
    static func arrange(_ lines: [Line]) -> String {
        let ordered = lines.filter { !$0.box.isEmpty }.sorted { $0.box.midY > $1.box.midY }
        var rows: [[Line]] = []
        for line in ordered {
            if let reference = rows.last?.first?.box,
               abs(reference.midY - line.box.midY) < min(reference.height, line.box.height) * 0.5 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.compactMap { row -> String? in
            let text = row.sorted { $0.box.minX < $1.box.minX }.map {
                $0.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }.joined(separator: " ")
            return text.rangeOfCharacter(from: .alphanumerics) == nil ? nil : text
        }.joined(separator: "\n")
    }

    private(set) var cues: [NoteCue] = []
    private var bytes = 0
    private var previous = ""
    private var confidence: Float = 0

    mutating func append(_ text: String, confidence: Float, window: Window) throws {
        // Do not fuse two separate utterances across a blank sample. Keep
        // changes to numbers and punctuation, including single-character cues.
        let key = text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
            .filter { !$0.isWhitespace }
        guard !key.isEmpty else {
            previous = ""
            return
        }
        let cue: NoteCue
        let joined = key == previous && cues.last?.end == window.start
        if joined, let last = cues.last {
            let best = confidence > self.confidence ? text : last.text
            cue = NoteCue(start: last.start, end: window.end, text: best)
        } else {
            cue = NoteCue(start: window.start, end: window.end, text: text)
        }
        let newBytes = bytes - (joined ? (cues.last?.text.utf8.count ?? 0) : 0) + cue.text.utf8.count
        guard newBytes <= TimelineNotes.byteLimit else {
            throw Failure("识别文字超过 4 MiB，请截取视频或缩小识别区域。")
        }
        if joined { cues.removeLast() }
        cues.append(cue)
        bytes = newBytes
        self.confidence = joined ? max(confidence, self.confidence) : confidence
        previous = key
    }
}
