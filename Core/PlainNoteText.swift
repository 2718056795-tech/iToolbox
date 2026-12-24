import Foundation

/// Render the Markdown produced by our importers. Unrecognized text stays
/// literal. In particular, never run replacement rules on code or JSON.
enum PlainNoteText {
    private static let divider = try? NSRegularExpression(pattern: #"^\|(?:[ \t]*:?-{3,}:?[ \t]*\|)+$"#)
    private static let clock = try? NSRegularExpression(pattern: #"^\d{1,3}:\d{2}(?::\d{2})?$"#)

    static func render(_ draft: String) throws -> String {
        var rest = draft[...]
        var output = ""
        output.reserveCapacity(draft.utf8.count)
        var fence: Substring?
        var table = false
        var skipDivider = false
        while !rest.isEmpty {
            try Task.checkCancellation()
            let end = rest.firstIndex(where: \.isNewline) ?? rest.endIndex
            var line = rest[..<end]
            let newline = end != rest.endIndex
            rest = rest[end...].dropFirst()
            if skipDivider { skipDivider = false; continue }
            if let marker = fence {
                if line.hasPrefix(marker), line.dropFirst(marker.count).allSatisfy(\.isWhitespace) {
                    fence = nil
                    continue
                }
                output.append(contentsOf: line)
                if newline { output.append("\n") }
                continue
            }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                fence = line.prefix { $0 == line.first }
                table = false
                continue
            }
            if !line.hasPrefix("|") || !line.hasSuffix("|") {
                table = false
            } else if !table, rest.first == "|" {
                let next = rest.prefix { !$0.isNewline }
                if next.utf8.count <= 4096,
                   divider?.firstMatch(in: String(next), range: NSRange(next.startIndex..., in: next)) != nil {
                    table = true
                    skipDivider = true
                }
            }
            if table {
                line = line.dropFirst().dropLast()
                if line.first == " " { line = line.dropFirst() }
                if line.last == " " { line = line.dropLast() }
            } else {
                if line == "---" || line == "***" || line == "___" { continue }
                if line == "\\---" || line.hasPrefix("\\- ") || line.hasPrefix("\\+ ") {
                    // Restore a literal line prefix escaped by the OCR exporter.
                    line = line.dropFirst()
                } else if line.first == "#" {
                    let hashes = line.prefix(7).prefix { $0 == "#" }.count
                    if hashes <= 6, line.dropFirst(hashes).first?.isWhitespace ?? true {
                        line = line.dropFirst(hashes + 1)
                    }
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") || line.hasPrefix("> ") {
                    // A spaced sign or comparison can change a measurement.
                    // Keep it in ambiguous numeric lines, including pasted TXT.
                    let body = line.dropFirst(2)
                    if line.first == "*" || !startsWithNumber(body) { line = body }
                }
            }
            try inline(line, table: table, into: &output)
            if newline { output.append("\n") }
        }
        return output
    }

    private static func startsWithNumber(_ body: Substring) -> Bool {
        var token = body.drop(while: \.isWhitespace)
        if let sign = token.first, "+-−".contains(sign) {
            token = token.dropFirst().drop(while: \.isWhitespace)
        }
        if token.first == "." || token.first == "," { token = token.dropFirst() }
        // "一" also satisfies Character.isNumber in list items like "一周计划".
        return token.unicodeScalars.first?.properties.generalCategory == .decimalNumber
    }

    private static func inline(_ line: Substring, table: Bool, into output: inout String) throws {
        if !table && !line.utf8.contains(where: { byte in
            switch byte {
            case 38, 42, 91, 92, 96: return true // &, *, [, backslash, backtick
            default: return false
            }
        }) {
            output.append(contentsOf: line)
            return
        }
        var rest = line
        var closing: String.Index?
        var count = 0
        // Consume escapes exactly once. A literal "\|" in a table is cell
        // data, and an escaped asterisk must not start an emphasis span.
        while let c = rest.first {
            count += 1
            if count.isMultiple(of: 4096) { try Task.checkCancellation() }
            if rest.startIndex == closing {
                rest = rest.dropFirst(2)
                closing = nil
                continue
            }
            rest = rest.dropFirst()
            switch c {
            case "\\":
                if let next = rest.first, "\\*_[]#|~`<>".contains(next) {
                    output.append(next)
                    rest = rest.dropFirst()
                    continue
                }
            case "|" where table:
                if output.last == " " { output.removeLast() }
                output.append("\t")
                if rest.first == " " { rest = rest.dropFirst() }
                continue
            case "<" where table && rest.hasPrefix("br>"):
                output.append("\n")
                rest = rest.dropFirst(3)
                continue
            case "&":
                if rest.hasPrefix("amp;") { output.append("&"); rest = rest.dropFirst(4); continue }
                if rest.hasPrefix("lt;") { output.append("<"); rest = rest.dropFirst(3); continue }
                if rest.hasPrefix("gt;") { output.append(">"); rest = rest.dropFirst(3); continue }
            case "*":
                if closing == nil, rest.first == "*", rest.dropFirst().first?.isWhitespace == false,
                   let end = rest.dropFirst().firstIndex(of: "*"), end != rest.dropFirst().startIndex,
                   rest[end...].hasPrefix("**") {
                    closing = end
                    rest = rest.dropFirst()
                    continue
                }
            case "`":
                if let end = rest.firstIndex(of: "`"), end != rest.startIndex {
                    output.append(contentsOf: rest[..<end])
                    rest = rest[end...].dropFirst()
                    continue
                }
            case "[":
                if let labelEnd = rest.firstIndex(where: { $0 == "[" || $0 == "]" }),
                   rest[labelEnd...].hasPrefix("](") {
                    let label = rest[..<labelEnd]
                    let target = rest[labelEnd...].dropFirst(2)
                    if let end = linkEnd(target) {
                        output.append(contentsOf: label)
                        // The source link is printed once above the timeline.
                        // Private paths and credentialed targets stay hidden.
                        if clock?.firstMatch(in: String(label), range: NSRange(label.startIndex..., in: label)) == nil,
                           target[..<end].utf8.count <= 8192,
                           let url = URLComponents(string: String(target[..<end])),
                           ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                           url.host != nil, url.user == nil, url.password == nil {
                            if !label.isEmpty { output.append(" ") }
                            output.append(contentsOf: target[..<end])
                        }
                        rest = target[end...].dropFirst()
                        continue
                    }
                }
            default: break
            }
            output.append(c)
        }
    }

    // A balanced pair of parentheses can be part of a URL. Never leave the
    // remainder of a hidden timestamp target in the displayed transcript.
    private static func linkEnd(_ target: Substring) -> String.Index? {
        var depth = 0
        for index in target.indices {
            switch target[index] {
            case "[": return nil
            case "(": depth += 1
            case ")" where depth == 0: return index
            case ")": depth -= 1
            default: break
            }
        }
        return nil
    }
}
