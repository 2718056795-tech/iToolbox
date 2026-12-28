import Foundation

/// One horizontal text fragment. Rectangles use displayed page points, measured
/// from the upper left after applying the PDF crop and page rotation.
struct WordLine: Equatable {
    let text: String
    let rect: CGRect
    let fontSize: CGFloat
    let bold: Bool
    var italic: Bool = false
    let color: UInt32 // 0xRRGGBB
    // During PDF sampling, preserve a whole uncertain number, including
    // any unmappable separator. These fragments must never enter the DOCX.
    var preservedInk: CGRect?

    /// Same visual row when baselines are close. Fragments that occupy the
    /// same column stay separate unless they share a baseline, so a bilingual
    /// label is not merged with the value sitting between its two lines.
    func sharesBand(with other: WordLine) -> Bool {
        // A decimal point is much shorter than the digits beside it, and its
        // midpoint sits on the baseline. Judge that row by the font size.
        let short = min(rect.height, other.rect.height) < min(fontSize, other.fontSize) * 0.45
        let unit = short ? min(fontSize, other.fontSize) : min(rect.height, other.rect.height, fontSize, other.fontSize)
        guard unit > 0 else { return false }
        let dy = abs(rect.midY - other.rect.midY)
        guard dy <= unit * 0.55 else { return false }
        let overlap = min(rect.maxX, other.rect.maxX) - max(rect.minX, other.rect.minX)
        let stacked = overlap > min(rect.width, other.rect.width) * 0.35
        return stacked ? dy <= unit * 0.28 : true
    }

    var looksLikeAmount: Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains(where: \.isNumber) else { return false }
        let allowed = CharacterSet(charactersIn: "0123456789.,+-()%¥$€£₩ ")
        return trimmed.unicodeScalars.allSatisfy {
            allowed.contains($0) || CharacterSet.decimalDigits.contains($0)
        }
    }
}

struct WordGraphic {
    let png: Data
    let rect: CGRect
}

/// Axis-aligned PDF fill or rule. Word stores these as DrawingML rectangles
/// so print stays sharp instead of resampling a one-pixel PNG strip.
struct WordShape {
    let rect: CGRect
    let fill: UInt32?
    let stroke: UInt32?
    let lineWidth: CGFloat
}

struct WordPage {
    let points: CGSize
    let lines: [WordLine]
    let graphics: [WordGraphic]
    var shapes: [WordShape] = []
}
