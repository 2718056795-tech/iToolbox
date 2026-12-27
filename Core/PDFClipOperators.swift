import Foundation

/// Build a diagnostic content stream in memory only. Replace the operator
/// in "re W n" with a space so no text, path, paint or byte offset moves.
/// Never search inside text, names, comments, dictionaries or inline images.
enum PDFClipOperators {
    private static func space(_ byte: UInt8) -> Bool {
        byte == 0 || byte == 9 || byte == 10 || byte == 12 || byte == 13 || byte == 32
    }

    private static func endsToken(_ byte: UInt8) -> Bool {
        switch byte {
        case 37, 40, 41, 47, 60, 62, 91, 93, 123, 125: return true
        default: return space(byte)
        }
    }

    static func comparison(_ stream: Data) throws -> Data? {
        try variants(stream)?.unclipped
    }

    private enum Argument { case string, array }

    /// Both controls originate from the same stream. The second leaves
    /// clipping and text advances intact but paints no glyphs. A contrasting
    /// background alone must never authenticate an invisible text layer.
    /// Only an explicit ink check may leave the first stream unchanged.
    static func variants(_ stream: Data, allowUnclippedText: Bool = false) throws
        -> (unclipped: Data, withoutText: Data)? {
        try Task.checkCancellation()
        guard !stream.isEmpty, stream.count <= 2 * 1024 * 1024 else { return nil }
        var bytes = [UInt8](stream)
        var i = 0, changes = 0
        var stack = [UInt8]()
        var hide = [Int]()
        var inText = false, showsText = false, arrayText = false
        var argument: Argument?
        var wasRectangle = false
        var pending: Int?
        while i < bytes.count {
            if i.isMultiple(of: 4096) { try Task.checkCancellation() }
            let start = i, c = bytes[i]
            i += 1
            if space(c) { continue }
            if c == 37 { // %
                while i < bytes.count, bytes[i] != 10, bytes[i] != 13 { i += 1 }
                continue
            }
            if let location = pending {
                guard c == 110, i == bytes.count || endsToken(bytes[i]) else { return nil }
                bytes[location] = 32
                changes += 1
                pending = nil
                continue
            }
            let followsRectangle = wasRectangle
            wasRectangle = false
            let previous = argument
            argument = nil
            switch c {
            case 40: // nested literal, including escaped parentheses and backslashes
                var depth = 1
                while i < bytes.count, depth > 0 {
                    let b = bytes[i]
                    i += 1
                    if b == 92 {
                        guard i < bytes.count else { return nil }
                        i += 1
                    } else if b == 40 { depth += 1 }
                    else if b == 41 { depth -= 1 }
                }
                guard depth == 0 else { return nil }
                if inText && i > start + 2 {
                    if stack.isEmpty { argument = .string }
                    else if stack.count == 1 && stack.last == 93 { arrayText = true }
                }
            case 47: // name
                while i < bytes.count, !endsToken(bytes[i]) { i += 1 }
            case 60:
                if i < bytes.count, bytes[i] == 60 {
                    i += 1
                    stack.append(62)
                } else {
                    var digits = false
                    while i < bytes.count, bytes[i] != 62 {
                        if !space(bytes[i]) {
                            if allowUnclippedText {
                                switch bytes[i] {
                                case 48...57, 65...70, 97...102: break
                                default: return nil
                                }
                            }
                            digits = true
                        }
                        i += 1
                    }
                    guard i < bytes.count else { return nil }
                    i += 1
                    if inText && digits {
                        if stack.isEmpty { argument = .string }
                        else if stack.count == 1 && stack.last == 93 { arrayText = true }
                    }
                }
            case 62:
                guard i < bytes.count, bytes[i] == 62, stack.popLast() == 62 else { return nil }
                i += 1
            case 91:
                if stack.isEmpty { arrayText = false }
                stack.append(93)
            case 93:
                guard stack.popLast() == 93 else { return nil }
                if stack.isEmpty && arrayText { argument = .array }
            case 41, 123, 125: return nil
            default:
                while i < bytes.count, !endsToken(bytes[i]) { i += 1 }
                guard stack.isEmpty else { continue }
                let token = bytes[start..<i]
                let begin = token.elementsEqual("BT".utf8)
                if begin || token.elementsEqual("Tr".utf8) {
                    guard hide.count < 32_000 else { return nil }
                    hide.append(i)
                }
                if allowUnclippedText {
                    if begin {
                        guard !inText else { return nil }
                        inText = true
                    } else if token.elementsEqual("ET".utf8) {
                        guard inText else { return nil }
                        inText = false
                    } else if inText && previous == .string && (token.elementsEqual("Tj".utf8)
                              || token.elementsEqual("'".utf8) || token.elementsEqual("\"".utf8)) {
                        showsText = true
                    } else if inText && previous == .array && token.elementsEqual("TJ".utf8) {
                        showsText = true
                    }
                }
                if token.elementsEqual("BI".utf8) || token.elementsEqual("ID".utf8)
                    || token.elementsEqual("EI".utf8) || token.elementsEqual("W*".utf8) {
                    return nil
                }
                if token.elementsEqual("W".utf8) {
                    guard followsRectangle else { return nil }
                    pending = start
                } else { wasRectangle = token.elementsEqual("re".utf8) }
            }
            guard stack.count <= 64 else { return nil }
        }
        try Task.checkCancellation()
        guard pending == nil, stack.isEmpty, !inText,
              changes > 0 || (allowUnclippedText && showsText) else { return nil }
        let invisible = Data(" 3 Tr ".utf8)
        let size = stream.count + hide.count * invisible.count
        guard size <= 2 * 1024 * 1024 else { return nil }
        var noText = Data()
        noText.reserveCapacity(size)
        var copied = stream.startIndex
        for (index, offset) in hide.enumerated() {
            if index.isMultiple(of: 256) { try Task.checkCancellation() }
            let end = stream.startIndex + offset
            noText.append(stream[copied..<end])
            noText.append(invisible)
            copied = end
        }
        noText.append(stream[copied...])
        return (Data(bytes), noText)
    }
}
