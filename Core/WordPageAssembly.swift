import Foundation

/// Rules shared by the PDF artwork pass and the Linux regression tests.
enum WordPageAssembly {
    /// Keep the text layer when most runs still have visible ink.
    /// A hidden OCR layer fails this check and stays a picture.
    static func keepsEditableText(sampled: Int, total: Int) -> Bool {
        total > 0 && sampled * 3 >= total
    }

    /// White lettering on a dark band disappears if the band is painted white
    /// before the ink is measured. `cleared` is the mistaken order.
    static func bandInkVisible(paper: UInt32, ink: UInt32, clearedToWhite: Bool) -> Bool {
        let background = clearedToWhite ? 0xFFFFFF : paper & 0xffffff
        let foreground = ink & 0xffffff
        func channel(_ value: UInt32, _ shift: UInt32) -> Int { Int((value >> shift) & 0xff) }
        let delta = abs(channel(background, 16) - channel(foreground, 16))
            + abs(channel(background, 8) - channel(foreground, 8))
            + abs(channel(background, 0) - channel(foreground, 0))
        return delta >= 24
    }

    /// Lines in the bottom band belong in the page footer, not in the body flow.
    static func isFooter(lineTop: CGFloat, lineHeight: CGFloat, pageHeight: CGFloat) -> Bool {
        guard pageHeight > 80, lineHeight > 0, lineTop.isFinite else { return false }
        return lineTop >= pageHeight - 36 && lineTop + lineHeight <= pageHeight + 2
    }

    /// Word bottom margin reserved for a footer, in twips. Body rows and the
    /// trailing spacer must end above this band or print emits a blank page.
    static let footerMarginTwips = 560
}
