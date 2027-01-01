import ImageIO
import PDFKit
import UIKit

/// The system DOCX preview can reflow page anchors into a table. Render the
/// actual export's XML, relationships and embedded pixels, never the input PDF.
/// This protected scratch file is only for viewing. Save and Share use the DOCX.
final class WordProofRender: Sendable {
    let url: URL

    init(_ output: URL) throws {
        guard try output.bytes() <= 258 * 1024 * 1024 else { throw WordDocument.large }
        let proof = try WordProof(Data(contentsOf: output, options: .mappedIfSafe))
        let directory = try DocumentDisk.job()
        let file = directory.appending(path: "Preview.pdf")
        do {
            try Self.render(proof, to: file)
            try DocumentDisk.verify(file, pages: proof.pages.count)
            url = file
        } catch {
            DocumentDisk.clean(directory)
            throw error
        }
    }

    deinit {
        let folder = url.deletingLastPathComponent()
        Task.detached(priority: .utility) { DocumentDisk.clean(folder) }
    }

    private static func render(_ proof: WordProof, to file: URL) throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
        var failure: Error?
        try renderer.writePDF(to: file) { context in
            do {
                for page in proof.pages {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        let bounds = CGRect(origin: .zero, size: page.size)
                        context.beginPage(withBounds: bounds, pageInfo: [:])
                        let g = context.cgContext
                        g.setFillColor(UIColor.white.cgColor)
                        g.fill(bounds)
                        for drawing in page.drawings {
                            try Task.checkCancellation()
                            try autoreleasepool {
                                if let path = drawing.part {
                                    let data = try proof.picture(path)
                                    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                                          CGImageSourceGetCount(source) == 1,
                                          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 4096
                                          ] as CFDictionary) else { throw WordDocument.invalid }
                                    UIImage(cgImage: image).draw(in: drawing.frame)
                                } else {
                                    if let fill = drawing.fill {
                                        g.setFillColor(color(fill).cgColor)
                                        g.fill(drawing.frame)
                                    }
                                    if let stroke = drawing.stroke, drawing.weight > 0 {
                                        g.setStrokeColor(color(stroke).cgColor)
                                        g.stroke(drawing.frame, width: drawing.weight)
                                    }
                                }
                            }
                        }
                        for line in page.lines {
                            try Task.checkCancellation()
                            draw(line, on: g, width: page.size.width)
                        }
                    }
                }
            } catch { failure = error }
        }
        if let failure { throw failure }
    }

    private static func color(_ value: Int) -> UIColor {
        UIColor(red: CGFloat((value >> 16) & 255) / 255, green: CGFloat((value >> 8) & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    private static func draw(_ line: WordProof.Line, on g: CGContext, width: CGFloat) {
        let available = max(1, (line.width ?? width) - line.left - line.right)
        let runs = line.runs.map { run -> (NSAttributedString, CGFloat, CGSize) in
            let family = run.bold ? (run.italic ? "HelveticaNeue-BoldItalic" : "HelveticaNeue-Bold")
                                   : (run.italic ? "HelveticaNeue-Italic" : "HelveticaNeue")
            let font = UIFont(name: family, size: run.size) ?? UIFont.systemFont(ofSize: run.size)
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color(run.color)]
            if let shade = run.shade { attributes[.backgroundColor] = color(shade) }
            let text = NSAttributedString(string: run.text, attributes: attributes)
            return (text, run.width, text.size())
        }
        let natural = runs.reduce(CGFloat.zero) { $0 + $1.2.width * $1.1 }
        let scale = min(1, available / max(natural, 0.01))
        let slack = max(0, available - natural * scale)
        var x = line.column + line.left
        if line.alignment == "right" { x += slack }
        if line.alignment == "center" { x += slack / 2 }
        for (text, factor, size) in runs {
            g.saveGState()
            g.translateBy(x: x, y: line.y + (line.height - size.height) / 2)
            g.scaleBy(x: factor * scale, y: 1)
            text.draw(at: .zero)
            g.restoreGState()
            x += size.width * factor * scale
        }
    }
}
