import Foundation

/// The SDK can suggest a nearby locale. Keep the user's requested spoken
/// language, even when several variants share the same written language code.
enum SpeechInput {
    static let whisperRate = 16_000.0
    static func audible(_ sample: Float) -> Bool { abs(sample) > 0.0001 }

    /// Whisper sometimes places the first cue at the start of a chunk even
    /// when it starts with several seconds of silence. Trim only the silent
    /// edges, preserving the decoder's context and short lead-in and tail.
    static func whisperWindow(_ samples: UnsafeBufferPointer<Float>, start: Double, end: Double) -> Range<Double>? {
        let stop = min(end, Double(samples.count) / whisperRate)
        guard start.isFinite, end.isFinite, start >= 0, start < stop else { return nil }
        let lower = min(Int(start * whisperRate), samples.count)
        let upper = min(Int(ceil(stop * whisperRate)), samples.count)
        let window = samples[lower..<upper]
        guard let first = window.firstIndex(where: audible), let last = window.lastIndex(where: audible) else {
            return nil
        }
        let onset = Double(first) / whisperRate
        let offset = Double(last + 1) / whisperRate
        let begin = onset - start >= 0.5 ? onset - 0.12 : start
        let finish = stop - offset >= 0.5 ? offset + 0.18 : stop
        return begin..<finish
    }

    static func accepts(_ actual: Locale, for requested: Locale) -> Bool {
        let language = actual.language.languageCode?.identifier
        guard let expected = requested.language.languageCode?.identifier else { return false }
        if expected == "zh" {
            let cantonese = language == "yue" || (language == "zh" && actual.region?.identifier == "HK")
            if requested.region?.identifier == "HK" { return cantonese }
            if cantonese { return false }
        }
        return language == expected
    }

    /// The extracted audio starts at zero. Timestamp against the original
    /// video, which can contain a silent lead-in before its first audio track.
    static func cue(_ text: String, start: TimeInterval, end: TimeInterval? = nil, duration: TimeInterval,
                    audioOffset: TimeInterval) throws -> NoteCue? {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        guard duration.isFinite, start.isFinite, start >= 0, start < duration,
              audioOffset >= 0, (audioOffset + start).isFinite else { throw InvalidTime() }
        // Some recognizers include trailing padding. Never let a phrase run
        // beyond the audio chunk when converting both times to video time.
        var finish: TimeInterval?
        if let end {
            guard end.isFinite, end > start else { throw InvalidTime() }
            let value = audioOffset + min(end, duration)
            guard value.isFinite, value > audioOffset + start else { throw InvalidTime() }
            finish = value
        }
        return NoteCue(start: audioOffset + start, end: finish, text: body)
    }

    struct Segment {
        let timestamp: TimeInterval
        let duration: TimeInterval
        let substringRange: NSRange
    }

    /// A silent clip can be skipped. Text without usable timing cannot be
    /// placed on the timeline by guessing the start of its 45-second chunk.
    static func cues(_ text: String, segments: [Segment], duration: TimeInterval,
                     audioOffset: TimeInterval) throws -> [NoteCue] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        guard let first = segments.first else { throw InvalidTime() }
        let formatted = text as NSString
        // Range(_:in:) may admit indices inside a surrogate pair on Darwin.
        // Validate both UTF-16 boundaries against complete graphemes explicitly.
        var boundaries: Set<Int> = [0]
        var units = 0
        for character in text {
            units += character.utf16.count
            boundaries.insert(units)
        }
        var output = [NoteCue]()
        var start = first.timestamp
        var previousStart = start
        var previousEnd = start
        var phraseEnd = start
        var previousLimit = 0
        var offset = 0
        func emit(until end: Int, before boundary: TimeInterval) throws {
            let part = formatted.substring(with: NSRange(location: offset, length: end - offset))
            // A word with no duration can occur at the end of a chunk. Keep
            // the estimate out of the next phrase or an untranscribed chunk.
            let finish = phraseEnd > start ? phraseEnd : min(start + 3, boundary)
            if let item = try cue(part, start: start, end: finish,
                                  duration: duration, audioOffset: audioOffset) {
                output.append(item)
            }
        }
        for segment in segments {
            // The recognizer uses UTF-16 offsets into its punctuated string.
            // Never splice a broken range into the preceding timed phrase.
            let range = segment.substringRange
            let next = range.location
            guard segment.timestamp.isFinite, segment.timestamp >= 0, segment.timestamp < duration,
                  segment.timestamp >= previousStart, segment.duration >= 0,
                  (segment.timestamp + segment.duration).isFinite,
                  next >= previousLimit, next < formatted.length, range.length > 0,
                  range.length <= formatted.length - next,
                  boundaries.contains(next), boundaries.contains(next + range.length)
            else { throw InvalidTime() }
            if next > offset, segment.timestamp - start >= 7 || segment.timestamp - previousEnd >= 1.2 {
                try emit(until: next, before: segment.timestamp)
                offset = next
                start = segment.timestamp
                phraseEnd = start
            }
            previousLimit = next + range.length
            previousStart = segment.timestamp
            previousEnd = segment.timestamp + segment.duration
            phraseEnd = max(phraseEnd, previousEnd)
        }
        try emit(until: formatted.length, before: duration)
        return output
    }

    struct InvalidTime: LocalizedError {
        var errorDescription: String? { "系统未返回有效的语音时间戳，请重试或导入字幕。" }
    }
}
