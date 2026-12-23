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

    struct InvalidTime: LocalizedError {
        var errorDescription: String? { "系统未返回有效的语音时间戳，请重试或导入字幕。" }
    }
}
