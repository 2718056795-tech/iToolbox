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

    /// Both controls originate from the same stream. The second leaves
    /// clipping and text advances intact but paints no glyphs. A contrasting
    /// background alone must never authenticate an invisible text layer.
    static func variants(_ stream: Data) throws -> (unclipped: Data, withoutText: Data)? {
        try Task.checkCancellation()
        guard !stream.isEmpty, stream.count <= 2 * 1024 * 1024 else { return nil }
        var bytes = [UInt8](stream)
        var i = 0, changes = 0
        var stack = [UInt8]()
        var hide = [Int]()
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
            case 47: // name
                while i < bytes.count, !endsToken(bytes[i]) { i += 1 }
            case 60:
                if i < bytes.count, bytes[i] == 60 {
                    i += 1
                    stack.append(62)
                } else {
                    while i < bytes.count, bytes[i] != 62 { i += 1 }
                    guard i < bytes.count else { return nil }
                    i += 1
                }
            case 62:
                guard i < bytes.count, bytes[i] == 62, stack.popLast() == 62 else { return nil }
                i += 1
            case 91: stack.append(93)
            case 93: guard stack.popLast() == 93 else { return nil }
            case 41, 123, 125: return nil
            default:
                while i < bytes.count, !endsToken(bytes[i]) { i += 1 }
                guard stack.isEmpty else { continue }
                let token = bytes[start..<i]
                if token.elementsEqual("BT".utf8) || token.elementsEqual("Tr".utf8) {
                    guard hide.count < 32_000 else { return nil }
                    hide.append(i)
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
        guard changes > 0, pending == nil, stack.isEmpty else { return nil }
        let invisible = Data(" 3 Tr ".utf8)
        let size = stream.count + hide.count * invisible.count
        guard size <= 2 * 1024 * 1024 else { return nil }
        var noText = Data()
        noText.reserveCapacity(size)
        var copied = stream.startIndex
        for offset in hide {
            let end = stream.startIndex + offset
            noText.append(stream[copied..<end])
            noText.append(invisible)
            copied = end
        }
        noText.append(stream[copied...])
        return (Data(bytes), noText)
    }
}
