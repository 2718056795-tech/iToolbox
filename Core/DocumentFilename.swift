import Foundation

/// A single file component, never a relative path. Check the entire input
/// before parsing its extension or discarding any part of a long name.
enum DocumentFilename {
    static let limit = 219
    enum Failure: Error { case invalid, tooLong }

    private static let forbidden = CharacterSet.controlCharacters
        .union(.newlines).union(CharacterSet(charactersIn: "/:\\\u{200D}"))

    static func component(_ name: String) throws -> String {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.unicodeScalars.first != "." else { throw Failure.invalid }
        for character in name where character.unicodeScalars.contains(where: forbidden.contains) {
            guard isJoinedEmoji(character) else { throw Failure.invalid }
        }
        return value
    }

    /// Workspace labels are metadata only. Reject the whole label rather than
    /// recovering the last path component of an untrusted provider string.
    static func pdfStem(_ label: String) -> String? {
        guard let name = try? component(label), name.suffix(4).lowercased() == ".pdf" else { return nil }
        return try? component(String(name.dropLast(4)))
    }

    /// Display-only metadata from an item provider. Never display a storage
    /// UUID, a path, a diagnostic or an unbounded provider-supplied label.
    static func sourceLabel(_ label: String?) -> String? {
        guard let label, label.utf8.prefix(1025).count <= 1024,
              let name = try? component(label),
              name.range(of: #"[0-9a-f]{8}(?:-?[0-9a-f]{4}){3}-?[0-9a-f]{12}"#,
                         options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        return name
    }

    // Foundation includes U+200D in controlCharacters. Only allow it between
    // emoji within one extended grapheme, never in ordinary text or a suffix.
    private static func isJoinedEmoji(_ character: Character) -> Bool {
        let parts = character.unicodeScalars.split(separator: "\u{200D}", omittingEmptySubsequences: false)
        guard parts.count > 1 else { return false }
        return parts.allSatisfy { part in
            guard let first = part.first, !first.isASCII, first.properties.isEmoji,
                  !first.properties.isEmojiModifier else { return false }
            let tail = part.dropFirst()
            if tail.isEmpty { return true }
            guard tail.count == 1, let modifier = tail.first else { return false }
            return modifier == "\u{FE0F}" ||
                (first.properties.isEmojiModifierBase && modifier.properties.isEmojiModifier)
        }
    }

    /// Explicit user edits must fit verbatim. Automatic names may drop whole
    /// graphemes, keeping any earlier disambiguation before the page suffix.
    static func available(_ name: String, _ ext: String, suffix: String = "", generated: Bool = false,
                          taken: (String) -> Bool) throws -> String {
        let stem = try component(name)
        if !ext.isEmpty {
            guard try component(ext) == ext else { throw Failure.invalid }
        }
        if !suffix.isEmpty {
            guard try component(suffix) == suffix else { throw Failure.invalid }
        }
        let ending = ext.isEmpty ? "" : "." + ext
        var base = stem
        var number = 1
        while true {
            let tail = suffix + (number == 1 ? "" : " (\(number))") + ending
            let budget = limit - tail.utf8.count
            if base.utf8.count > budget {
                guard generated, budget > 0 else { throw Failure.tooLong }
                base = shortened(stem, budget: budget)
            }
            let candidate = base + tail
            if !taken(candidate) { return candidate }
            number += 1
        }
    }

    private static func shortened(_ base: String, budget: Int) -> String {
        // Only preserve a number that could have come from a previous stage.
        let ordinal = base.range(of: #" \([1-9][0-9]*\)$"#, options: .regularExpression)
            .map { String(base[$0]) }
            .flatMap { $0.utf8.count < budget ? $0 : nil } ?? ""
        var remaining = budget - ordinal.utf8.count
        let prefix = base.dropLast(ordinal.count).prefix { character in
            remaining -= character.utf8.count
            return remaining >= 0
        }.trimmingCharacters(in: .whitespacesAndNewlines)
        // Even a single composed character can exceed the entire byte budget.
        return (prefix.isEmpty ? "_" : prefix) + ordinal
    }
}
