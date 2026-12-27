import Foundation

/// A decimal point is a short glyph on the baseline. PDFKit can report a box
/// whose midpoint sits below the digits, and ink sampling can shift its color
/// by a few levels. Those fragments still belong to one amount.
enum WordAmount {
    static func isTokenCharacter(_ character: Character) -> Bool {
        character.isNumber || character == "." || character == "," || character == "+" || character == "-"
    }

    static func continues(_ run: String, _ character: Character) -> Bool {
        guard isTokenCharacter(character) else { return false }
        guard let last = run.last else {
            return character.isNumber || character == "." || character == "-" || character == "+"
        }
        return isTokenCharacter(last)
    }

    static func isToken(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && trimmed.allSatisfy(isTokenCharacter) && trimmed.contains(where: \.isNumber)
    }

    static func colorsMatch(_ left: UInt32, _ right: UInt32) -> Bool {
        func channel(_ value: UInt32, _ shift: UInt32) -> Int { Int((value >> shift) & 0xff) }
        return abs(channel(left, 16) - channel(right, 16)) <= 28
            && abs(channel(left, 8) - channel(right, 8)) <= 28
            && abs(channel(left, 0) - channel(right, 0)) <= 28
    }

    /// Keep the usual half-em threshold for styled text. A quantity in a
    /// smaller font must not borrow the next number's larger allowance.
    static func columnGap(_ left: WordLine, _ right: WordLine) -> CGFloat {
        let numbers = left.text.last?.isNumber == true && right.text.first?.isNumber == true
        return (numbers ? min(left.fontSize, right.fontSize) : right.fontSize) * 0.5
    }

    /// Join neighbouring fragments of one amount so `document.xml` keeps `17.25`
    /// in a single text node. A real column gap stays split.
    static func merge(_ runs: [WordLine]) -> [WordLine] {
        var result = [WordLine]()
        for run in runs {
            guard let last = result.last,
                  isToken(last.text), isToken(run.text),
                  last.bold == run.bold, last.italic == run.italic,
                  colorsMatch(last.color, run.color),
                  continues(last.text, run.text.first ?? " "),
                  run.rect.minX - last.rect.maxX < columnGap(last, run)
            else {
                result.append(run)
                continue
            }
            let joined = last.text + run.text
            guard isToken(joined) else {
                result.append(run)
                continue
            }
            result[result.count - 1] = WordLine(
                text: joined,
                rect: last.rect.union(run.rect),
                fontSize: max(last.fontSize, run.fontSize),
                bold: last.bold,
                italic: last.italic,
                color: last.color
            )
        }
        return result
    }
}
