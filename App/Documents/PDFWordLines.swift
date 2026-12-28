import PDFKit
import UIKit

/// The caller checks copy permission. An empty array means no native text,
/// while nil asks the caller to preserve the entire page as an image.
enum PDFWordLines {
    static func read(_ page: PDFPage, points: CGSize) throws -> [WordLine]? {
        try Task.checkCancellation()
        let count = page.numberOfCharacters
        guard (0...32_000).contains(count) else { return nil }
        let text = page.string ?? ""
        try Task.checkCancellation()
        guard text.utf16.count == count else { return nil }
        guard !text.isEmpty else { return [] }
        guard let layout = Layout(page, points: points) else { return nil }
        let styled = page.attributedString
        // PDFKit can return style runs that do not line up with the page
        // string. Keep the readable characters and drop only the mismatched styles.
        let styles = styled.flatMap { value -> NSAttributedString? in
            value.length == count && value.string.utf16.elementsEqual(text.utf16) ? value : nil
        }
        try Task.checkCancellation()

        var lines = [WordLine]()
        var unmapped = [CGRect]()
        var run = ""
        var spaces = ""
        var bounds = CGRect.null
        var previous = CGRect.null
        var style = Style()
        var effective = NSRange(location: 0, length: 0)
        var offset = 0
        var glyphOffset = 0
        let indexing = WordGlyphBox.indexing(text, rotated: layout.rotation % 180 != 0, fontSize: { index in
            guard let styles, index >= 0, index < styles.length else { return nil }
            return Style(styles.attributes(at: index, effectiveRange: nil)).size
        }) {
            page.characterBounds(at: $0)
        }
        guard indexing != .ambiguous else { return nil }
        var repeated = 0
        var stacked = 0

        func finish() {
            if !run.isEmpty {
                lines.append(WordLine(text: run, rect: bounds,
                                      fontSize: style.size ?? bounds.height * 0.85,
                                      bold: style.bold, italic: style.italic, color: style.color))
            }
            run = ""
            spaces = ""
            bounds = .null
            previous = .null
            repeated = 0
        }

        // PDFKit and NSAttributedString index UTF-16. Keep each grapheme
        // intact, including surrogate pairs, combining marks and CRLF.
        for character in text {
            try Task.checkCancellation()
            let length = character.utf16.count
            defer {
                offset += length
                if indexing == .indexed || !character.isNewline { glyphOffset += length }
            }
            if character.isWhitespace {
                stacked = 0
                if character.isNewline || character == "\t" || spaces.count >= 2 {
                    finish()
                } else if !run.isEmpty {
                    spaces.append(character)
                }
                continue
            }
            guard length <= 64 else { return nil }
            guard character.unicodeScalars.allSatisfy(readable) else {
                // Keep the printed glyph and its number together. If we
                // cannot locate the glyph, do not guess at a safe amount.
                guard unmapped.count < 256, let box = layout.bounds(
                    page, range: glyphOffset..<(glyphOffset + length)
                ) else { return nil }
                unmapped.append(box)
                finish()
                continue
            }
            if let styles, offset >= NSMaxRange(effective) {
                let next = Style(styles.attributes(at: offset, effectiveRange: &effective))
                if next != style {
                    // A decimal point can pick up a slightly different font
                    // run. Keep it inside the amount instead of opening a new line.
                    if !run.isEmpty, WordAmount.continues(run, character) {
                        // Keep the digits' style. The point is the same amount.
                    } else {
                        run += spaces
                        finish()
                        style = next
                    }
                }
            }
            let fontSize = style.size ?? 12
            let measured = layout.bounds(page, range: glyphOffset..<(glyphOffset + length))
            // Never "repair" an off-crop character by appending it to the
            // visible word. A cropped PDF can still contain the complete run.
            if measured == nil && layout.cropped { return nil }
            let box: CGRect
            let onBaseline = previous.isNull || measured.map {
                abs($0.midY - previous.midY) <= max(previous.height, fontSize) * 0.6
            } ?? false
            // A space already marks a column break. Inside a word, a box that
            // jumps across the page is a bad glyph, as A001's last digit was.
            let beside = previous.isNull || !spaces.isEmpty || measured.map {
                let gap = max($0.minX - previous.maxX, previous.minX - $0.maxX)
                return gap <= fontSize * 2
            } ?? false
            if let measured, WordGlyphBox.usable(measured, fontSize: fontSize), onBaseline, beside {
                box = measured
            } else if !previous.isNull, spaces.isEmpty, measured == nil || onBaseline {
                // PDFKit can return an empty box for a trailing digit, or a
                // box as wide as the rest of the line. Never move a measured
                // glyph from another baseline or bridge a column separator.
                box = WordGlyphBox.following(previous, fontSize: fontSize)
            } else {
                return nil
            }

            if !previous.isNull {
                // Measure between ink boxes, never the PDF's synthetic spaces.
                // A space inserted by PDFKit can span an entire table gutter.
                let glyphHeight = min(previous.height, box.height)
                // The dot in 17.25 is short and sits on the baseline. Comparing
                // its midpoint with the digit midpoint against the dot's own
                // height splits the amount into separate runs.
                let height = WordAmount.continues(run, character) ? max(glyphHeight, fontSize * 0.8) : glyphHeight
                let gap = max(box.minX - previous.maxX, previous.minX - box.maxX)
                let newRow = abs(box.midY - bounds.midY) > height * 0.5
                // Ligatures can share a box. A whole word at one point, or
                // continuous vertical writing, cannot be laid out horizontally.
                repeated = box == previous ? repeated + 1 : 0
                let vertical = newRow && abs(box.midX - previous.midX) < height * 0.25
                    && abs(box.midY - previous.midY) <= height * 1.3
                stacked = vertical ? stacked + 1 : 0
                guard repeated < 3, stacked < 2 else { return nil }
                if newRow || gap > height * 0.75 {
                    finish()
                }
            }
            guard lines.count < 1_024 else { return nil }
            run += spaces
            spaces = ""
            run.append(character)
            bounds = bounds.union(box)
            previous = box
        }
        finish()
        try Task.checkCancellation()
        guard let rows = ordered(lines) else { return nil }
        return try WordAmount.protectingNumbers(rows, near: unmapped)
    }

    private struct Style: Equatable {
        let size: CGFloat?
        let bold: Bool
        let italic: Bool
        let color: UInt32

        init(_ attributes: [NSAttributedString.Key: Any] = [:]) {
            let font = attributes[.font] as? UIFont
            let points = font?.pointSize ?? 0
            size = points > 0 && points < 30_000 ? points : nil
            let traits = font?.fontDescriptor.symbolicTraits ?? []
            let name = font?.fontName ?? ""
            // Subset fonts often drop the symbolic trait and keep the style
            // only in the PostScript name, including the blue header labels.
            bold = traits.contains(.traitBold) || name.localizedCaseInsensitiveContains("Bold")
            italic = traits.contains(.traitItalic)
                || name.localizedCaseInsensitiveContains("Italic")
                || name.localizedCaseInsensitiveContains("Oblique")
            color = rgb(attributes[.foregroundColor] as? UIColor)
        }
    }

    private static func readable(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .privateUse, .unassigned: return false
        default: return scalar.value != 0xfffd && scalar.value != 0xfffc
        }
    }

    private static func rgb(_ color: UIColor?) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard let color else { return 0 }
        if !color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            var white: CGFloat = 0
            guard color.getWhite(&white, alpha: &a) else { return 0 }
            r = white; g = white; b = white
        }
        func byte(_ value: CGFloat) -> UInt32 {
            guard value.isFinite else { return 0 }
            return UInt32((min(1, max(0, value)) * 255).rounded())
        }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    // Bucket by row before sorting by x. PDF text streams can paint a whole
    // column at a time, and amounts can sit a fraction above their labels.
    private static func ordered(_ lines: [WordLine]) -> [WordLine]? {
        var result = lines.sorted { $0.rect.midY < $1.rect.midY }
        var first = 0
        while first < result.count {
            let anchor = result[first]
            var end = first + 1
            while end < result.count {
                guard anchor.sharesBand(with: result[end]) else { break }
                end += 1
            }
            result[first..<end].sort { $0.rect.minX < $1.rect.minX }
            for i in (first + 1)..<end {
                let left = result[i - 1].rect, right = result[i].rect
                guard left.maxX - right.minX <= min(left.width, right.width) * 0.25 else { return nil }
            }
            first = end
        }
        return result
    }

    private struct Layout {
        let crop: CGRect
        let rotation: Int
        let cropped: Bool

        init?(_ page: PDFPage, points: CGSize) {
            let angle = (page.rotation % 360 + 360) % 360
            guard angle % 90 == 0, let ref = page.pageRef,
                  (Int(ref.rotationAngle) % 360 + 360) % 360 == angle,
                  let layout = PDFRaster.png.layout(mediaBox: ref.getBoxRect(.mediaBox),
                                                     cropBox: ref.getBoxRect(.cropBox),
                                                     sourceRotation: angle, rotation: 0) else { return nil }
            crop = layout.crop
            cropped = layout.crop != ref.getBoxRect(.mediaBox)
            rotation = angle
            let size = angle % 180 == 0 ? crop.size : CGSize(width: crop.height, height: crop.width)
            guard min(points.width, points.height) > 0, max(points.width, points.height) < 30_000,
                  abs(points.width - size.width) < 1, abs(points.height - size.height) < 1
            else { return nil }
        }

        func bounds(_ page: PDFPage, range: Range<Int>) -> CGRect? {
            var rect = CGRect.null
            for index in range {
                let box = page.characterBounds(at: index)
                // Continuation units may have no independent glyph.
                if box.isNull || box.isEmpty { continue }
                guard !box.isInfinite, box.minX.isFinite, box.minY.isFinite,
                      box.maxX.isFinite, box.maxY.isFinite else { return nil }
                rect = rect.union(box)
            }
            // Avoid exposing cropped text or silently losing a visible letter.
            let allowed = cropped ? crop : crop.insetBy(dx: -1, dy: -1)
            guard !rect.isNull, allowed.contains(rect) else { return nil }
            let box = rect.intersection(crop)
            guard !box.isEmpty else { return nil }
            // PDF page space is bottom-left, unrotated. Rotate clockwise
            // about the visible crop and return top-left display coordinates.
            switch rotation {
            case 0:
                return CGRect(x: box.minX - crop.minX, y: crop.maxY - box.maxY,
                              width: box.width, height: box.height)
            case 90:
                return CGRect(x: box.minY - crop.minY, y: box.minX - crop.minX,
                              width: box.height, height: box.width)
            case 180:
                return CGRect(x: crop.maxX - box.maxX, y: box.minY - crop.minY,
                              width: box.width, height: box.height)
            default:
                return CGRect(x: crop.maxY - box.maxY, y: crop.maxX - box.maxX,
                              width: box.height, height: box.width)
            }
        }
    }
}
