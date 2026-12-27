import Foundation
import PDFKit

/// A subset font may prevent matching its PDF bytes to a particular cell,
/// or a mark in that cell may account for all of a glyph's apparent ink.
/// For a limited class of plain documents, use two independent render
/// controls in memory. Only the original page supplies Word content.
final class PDFWordClipProof {
    private let source: URL
    private var loaded = false
    private var cache: PDFClipComparison.Index?

    init(source: URL) { self.source = source }

    private func index() throws -> PDFClipComparison.Index? {
        if !loaded {
            loaded = true
            var fresh = source
            fresh.removeAllCachedResourceValues()
            guard let size = try fresh.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  (1...16 * 1024 * 1024).contains(size) else { return nil }
            let data = try Data(contentsOf: source, options: .alwaysMapped)
            guard data.count == size else { return nil }
            cache = try PDFClipComparison.Index(in: data)
        }
        return cache
    }

    /// When the strict clip proof cannot accept the page, keep only lines
    /// whose glyphs still paint visible ink. Hidden or clipped-away text
    /// stays in the page image.
    func visibleText(_ page: PDFPage, points: CGSize) throws -> [WordLine] {
        do {
            return try autoreleasepool { try recover(page, points: points) }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return []
        }
    }

    func isUnchanged(_ page: PDFPage) throws -> Bool {
        do {
            return try autoreleasepool { try compare(page) }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return false
        }
    }

    private func recover(_ page: PDFPage, points: CGSize) throws -> [WordLine] {
        try Task.checkCancellation()
        guard try PDFTextVisibility.usesOrdinaryInk(page),
              let lines = try PDFWordLines.read(page, points: points), !lines.isEmpty,
              source.isFileURL, let original = page.document,
              Self.sameFile(original.documentURL, source),
              !original.isEncrypted, !original.isLocked, original.allowsCopying,
              let ref = page.pageRef, let input = Self.stream(ref),
              let index = try index(),
              let raw = index.encodedStream(length: input.length, flate: input.flate),
              let decoded = try PDFClipPayload.decode(raw, flate: input.flate),
              let views = try PDFClipOperators.variants(decoded, allowUnclippedText: true),
              views.withoutText != decoded else { return [] }
        let position = original.index(for: page)
        guard (0..<original.pageCount).contains(position),
              let opened = try index.replacingSingleStream(encodedLength: input.length,
                                                           flate: input.flate, with: views.unclipped),
              let openDoc = PDFDocument(data: opened), openDoc.pageCount == original.pageCount,
              let unclipped = openDoc.page(at: position)?.pageRef,
              let bytes = try index.replacingSingleStream(encodedLength: input.length,
                                                          flate: input.flate, with: views.withoutText),
              let doc = PDFDocument(data: bytes), doc.pageCount == original.pageCount,
              let noText = doc.page(at: position)?.pageRef else { return [] }
        defer {
            withExtendedLifetime(openDoc) {}
            withExtendedLifetime(doc) {}
        }
        let kept = try PDFWordClipInk.keepingVisible(lines, on: page, unclipped: unclipped, withoutText: noText)
        return kept.count == lines.count ? kept : []
    }

    private func compare(_ page: PDFPage) throws -> Bool {
        try Task.checkCancellation()
        guard source.isFileURL, let original = page.document,
              Self.sameFile(original.documentURL, source),
              !original.isEncrypted, !original.isLocked, original.allowsCopying,
              page.numberOfCharacters > 0, page.numberOfCharacters <= 32_000,
              let ref = page.pageRef, let input = Self.stream(ref),
              let index = try index(),
              let raw = index.encodedStream(length: input.length, flate: input.flate),
              let decoded = try PDFClipPayload.decode(raw, flate: input.flate),
              let views = try PDFClipOperators.variants(decoded, allowUnclippedText: true),
              views.withoutText != decoded else { return false }

        let position = original.index(for: page)
        guard (0..<original.pageCount).contains(position) else { return false }

        func control(_ content: Data) throws -> PDFDocument? {
            try Task.checkCancellation()
            guard let bytes = try index.replacingSingleStream(encodedLength: input.length,
                                                              flate: input.flate, with: content),
                  let doc = PDFDocument(data: bytes), !doc.isEncrypted, !doc.isLocked,
                  doc.allowsCopying, doc.pageCount == original.pageCount,
                  let probe = doc.page(at: position)?.pageRef,
                  ref.rotationAngle == probe.rotationAngle,
                  ref.getBoxRect(.mediaBox) == probe.getBoxRect(.mediaBox),
                  ref.getBoxRect(.cropBox) == probe.getBoxRect(.cropBox),
                  let part = Self.stream(probe), !part.flate, part.length == content.count else { return nil }
            // Only read back the newly constructed, uncompressed, bounded
            // stream. This also verifies which object the PDF reader resolved.
            var format = CGPDFDataFormat.raw
            guard let plain = CGPDFStreamCopyData(part.stream, &format) as Data?,
                  format == .raw, plain == content else { return nil }
            return doc
        }

        guard let compared = try control(views.unclipped), let other = compared.page(at: position),
              let probe = other.pageRef, page.numberOfCharacters == other.numberOfCharacters,
              let a = page.string, let b = other.string, a.utf16.elementsEqual(b.utf16),
              try PDFTextVisibility.isUncovered(other) else { return false }
        defer { withExtendedLifetime(compared) {} }
        for i in 0..<page.numberOfCharacters {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            guard page.characterBounds(at: i) == other.characterBounds(at: i) else { return false }
        }
        return try PDFTextVisibility.verifyInkControl(other) {
            guard try Self.identicalPixels(ref, probe),
                  let suppressed = try control(views.withoutText),
                  let noText = suppressed.page(at: position)?.pageRef else { return false }
            defer { withExtendedLifetime(suppressed) {} }
            return try PDFWordClipInk.verify(page, against: probe, withoutText: noText)
        }
    }

    /// PDFKit may report the document URL with a different symlink spelling
    /// than the file passed into conversion. Compare the resolved paths.
    private static func sameFile(_ document: URL?, _ source: URL) -> Bool {
        guard let document else { return false }
        return document.resolvingSymlinksInPath().standardizedFileURL
            == source.resolvingSymlinksInPath().standardizedFileURL
    }

    private static func stream(_ page: CGPDFPage) -> (stream: CGPDFStreamRef, length: Int, flate: Bool)? {
        var part: CGPDFStreamRef?
        var length: CGPDFInteger = 0
        var filter: UnsafePointer<CChar>?
        guard let root = page.dictionary,
              CGPDFDictionaryGetStream(root, "Contents", &part), let part,
              let attributes = CGPDFStreamGetDictionary(part),
              CGPDFDictionaryGetInteger(attributes, "Length", &length),
              (1...PDFClipPayload.limit).contains(Int(length)) else { return nil }
        let flate = CGPDFDictionaryGetName(attributes, "Filter", &filter)
        if flate {
            guard let filter, String(cString: filter) == "FlateDecode" else { return nil }
        }
        guard CGPDFDictionaryGetCount(attributes) == (flate ? 2 : 1) else { return nil }
        return (part, Int(length), flate)
    }

    /// Verify the exact output pixels. Ignore only row padding outside
    /// the image. Even a barely visible decimal point must be retained.
    private static func identicalPixels(_ original: CGPDFPage, _ probe: CGPDFPage) throws -> Bool {
        try autoreleasepool {
            try Task.checkCancellation()
            guard let a = PDFRaster.png.render(original, transparent: true),
                  let b = PDFRaster.png.render(probe, transparent: true),
                  a.width == b.width, a.height == b.height, a.bitsPerPixel == 32, b.bitsPerPixel == 32,
                  a.bitmapInfo == b.bitmapInfo, let first = a.dataProvider?.data, let second = b.dataProvider?.data,
                  CFDataGetLength(first) >= a.bytesPerRow * a.height,
                  CFDataGetLength(second) >= b.bytesPerRow * b.height,
                  let x = CFDataGetBytePtr(first), let y = CFDataGetBytePtr(second) else { return false }
            defer { withExtendedLifetime((first, second)) {} }
            for row in 0..<a.height {
                if row.isMultiple(of: 128) { try Task.checkCancellation() }
                if memcmp(x.advanced(by: row * a.bytesPerRow), y.advanced(by: row * b.bytesPerRow),
                          a.width * 4) != 0 { return false }
            }
            return true
        }
    }
}
