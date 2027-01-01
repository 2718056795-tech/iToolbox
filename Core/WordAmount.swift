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

    /// A private-use glyph between 48 and 27 may paint a decimal point.
    /// Removing the glyph and joining the two runs would publish 4827.
    /// Use displayed coordinates because PDF painting order can differ from
    /// the order of cells. Keep adjoining styled fragments of the same value.
    static func protectingNumbers(_ lines: [WordLine], near missing: [CGRect]) throws -> [WordLine] {
        guard !missing.isEmpty, !lines.isEmpty else { return lines }
        var marked = lines
        var start = 0
        var area = CGRect.null
        var hasDigit = false
        var touchesMissingGlyph = false
        func finish(before end: Int) {
            if hasDigit && touchesMissingGlyph {
                for index in start..<end { marked[index].preservedInk = area }
            }
            start = end
            area = .null
            hasDigit = false
            touchesMissingGlyph = false
        }
        for (i, line) in lines.enumerated() {
            try Task.checkCancellation()
            let numeric = line.text.contains(where: \.isNumber)
            let symbol = !numeric && !line.text.isEmpty && line.text.unicodeScalars.allSatisfy {
                $0.properties.generalCategory == .currencySymbol ||
                    ".,+-−﹣－＋()（）％%‰eE'’，．٫٬".unicodeScalars.contains($0)
            }
            guard numeric || symbol else {
                finish(before: i)
                start = i + 1
                continue
            }
            var occupied = line.rect
            var uncertain = false
            let neighborhood = line.rect.insetBy(dx: -line.fontSize * 0.6, dy: -line.fontSize * 0.10)
            for glyph in missing where neighborhood.intersects(glyph) {
                uncertain = true
                occupied = occupied.union(glyph)
            }
            if i > start {
                let prior = lines[i - 1]
                // A missing digit can be wider than the column threshold.
                // Only the space *outside* that glyph is a gap. Otherwise
                // a detached minus may overlap the protected ink by a pixel
                // and force every remaining cell on the page into an image.
                if !prior.sharesBand(with: line) || occupied.minX - area.maxX >= columnGap(prior, line) {
                    finish(before: i)
                }
            }
            hasDigit = hasDigit || numeric
            touchesMissingGlyph = touchesMissingGlyph || uncertain
            area = area.union(occupied)
        }
        finish(before: lines.count)
        return marked
    }

    /// Join neighbouring fragments of one amount so `document.xml` keeps `17.25`
    /// in a single text node. A real column gap stays split.
    static func merge(_ runs: [WordLine]) -> [WordLine] {
        var result = [WordLine]()
        for run in runs {
            guard let last = result.last,
                  last.preservedInk == nil, run.preservedInk == nil,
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
