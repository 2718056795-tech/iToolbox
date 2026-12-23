import Foundation

/// The SDK can suggest a nearby locale. Keep the user's requested spoken
/// language, even when several variants share the same written language code.
enum SpeechInput {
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
    static func cue(_ text: String, start: TimeInterval, duration: TimeInterval,
                    audioOffset: TimeInterval) throws -> NoteCue? {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        guard duration.isFinite, start.isFinite, start >= 0, start < duration,
              audioOffset >= 0, (audioOffset + start).isFinite else { throw InvalidTime() }
        return NoteCue(start: audioOffset + start, text: body)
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
        var previousLimit = 0
        var offset = 0
        func emit(until end: Int) throws {
            let part = formatted.substring(with: NSRange(location: offset, length: end - offset))
            if let item = try cue(part, start: start, duration: duration, audioOffset: audioOffset) {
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
                try emit(until: next)
                offset = next
                start = segment.timestamp
            }
            previousLimit = next + range.length
            previousStart = segment.timestamp
            previousEnd = segment.timestamp + segment.duration
        }
        try emit(until: formatted.length)
        return output
    }

    struct InvalidTime: LocalizedError {
        var errorDescription: String? { "系统未返回有效的语音时间戳，请重试或导入字幕。" }
    }
}
