import Foundation

/// One horizontal text fragment. Rectangles use displayed page points, measured
/// from the upper left after applying the PDF crop and page rotation.
struct WordLine {
    let text: String
    let rect: CGRect
    let fontSize: CGFloat
    let bold: Bool
    let color: UInt32 // 0xRRGGBB
}

struct WordGraphic {
    let png: Data
    let rect: CGRect
}

struct WordPage {
    let points: CGSize
    let lines: [WordLine]
    let graphics: [WordGraphic]
}
