import PDFKit
import UIKit

/// Pull embedded PDF images, including soft-mask alpha, and keep the original
/// placement. Raster crops of the flattened page lose transparency and resample
/// the logo, so native XObjects are preferred whenever the content stream
/// still records a transform and a Do operator.
enum PDFWordImages {
    static func extract(_ page: PDFPage, points: CGSize) throws -> [WordGraphic] {
        try Task.checkCancellation()
        guard let ref = page.pageRef, let dictionary = ref.dictionary else { return [] }
        let angle = (page.rotation % 360 + 360) % 360
        guard angle % 90 == 0,
              let layout = PDFRaster.png.layout(mediaBox: ref.getBoxRect(.mediaBox),
                                                cropBox: ref.getBoxRect(.cropBox),
                                                sourceRotation: angle, rotation: 0)
        else { return [] }
        var resources: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources else { return [] }
        var xobjects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(resources, "XObject", &xobjects), let xobjects else { return [] }
        var images = [String: Data]()
        var forms = [String: CGPDFStreamRef]()
        collect(xobjects, images: &images, forms: &forms, depth: 0)
        guard !images.isEmpty else { return [] }
        let placements = placements(in: ref, crop: layout.crop, rotation: angle, points: points,
                                    images: images, forms: forms, depth: 0)
        var graphics = [WordGraphic]()
        for item in placements {
            try Task.checkCancellation()
            guard item.rect.width > 0.5, item.rect.height > 0.5,
                  layout.crop.intersects(item.pdfRect) else { continue }
            graphics.append(WordGraphic(png: item.png, rect: item.rect))
        }
        return graphics
    }

    private static func collect(_ xobjects: CGPDFDictionaryRef, images: inout [String: Data],
                                forms: inout [String: CGPDFStreamRef], depth: Int) {
        guard depth < 6 else { return }
        var pendingForms = [CGPDFStreamRef]()
        CGPDFDictionaryApplyBlock(xobjects, { key, object, _ in
            let name = String(cString: key)
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let dictionary = CGPDFStreamGetDictionary(stream) else { return true }
            var subtype: UnsafePointer<CChar>?
            guard CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype else { return true }
            switch String(cString: subtype) {
            case "Image":
                if images[name] == nil, let png = png(from: stream, dictionary: dictionary) {
                    images[name] = png
                }
            case "Form":
                if forms[name] == nil {
                    forms[name] = stream
                    pendingForms.append(stream)
                }
            default:
                break
            }
            return true
        }, nil)
        for stream in pendingForms {
            guard let dictionary = CGPDFStreamGetDictionary(stream) else { continue }
            var resources: CGPDFDictionaryRef?
            var nested: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources,
               CGPDFDictionaryGetDictionary(resources, "XObject", &nested), let nested {
                collect(nested, images: &images, forms: &forms, depth: depth + 1)
            }
        }
    }

    private static func png(from stream: CGPDFStreamRef, dictionary: CGPDFDictionaryRef) -> Data? {
        var format = CGPDFDataFormat.raw
        guard let copied = CGPDFStreamCopyData(stream, &format) else { return nil }
        let data = copied as Data
        var width: CGPDFInteger = 0, height: CGPDFInteger = 0
        guard CGPDFDictionaryGetInteger(dictionary, "Width", &width),
              CGPDFDictionaryGetInteger(dictionary, "Height", &height),
              (1...4096).contains(width), (1...4096).contains(height) else { return nil }
        let image: CGImage?
        if format == .jpegEncoded {
            image = UIImage(data: data)?.cgImage
        } else {
            image = bitmap(data, width: Int(width), height: Int(height), dictionary: dictionary)
        }
        guard let image else { return nil }
        let masked = applySoftMask(image, dictionary: dictionary) ?? image
        return UIImage(cgImage: masked).pngData()
    }

    private static func bitmap(_ data: Data, width: Int, height: Int, dictionary: CGPDFDictionaryRef) -> CGImage? {
        var bits: CGPDFInteger = 8
        CGPDFDictionaryGetInteger(dictionary, "BitsPerComponent", &bits)
        guard bits == 8 else { return nil }
        let components = colorComponents(dictionary)
        guard components == 1 || components == 3, data.count >= width * height * components else { return nil }
        let space = components == 1 ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
        let alpha = CGImageAlphaInfo.none.rawValue
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8 * components,
                       bytesPerRow: width * components, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: alpha), provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func colorComponents(_ dictionary: CGPDFDictionaryRef) -> Int {
        var name: UnsafePointer<CChar>?
        if CGPDFDictionaryGetName(dictionary, "ColorSpace", &name), let name {
            switch String(cString: name) {
            case "DeviceGray", "CalGray": return 1
            case "DeviceRGB", "CalRGB": return 3
            default: break
            }
        }
        var array: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(dictionary, "ColorSpace", &array), let array, CGPDFArrayGetCount(array) >= 1 {
            var spaceName: UnsafePointer<CChar>?
            if CGPDFArrayGetName(array, 0, &spaceName), let spaceName {
                switch String(cString: spaceName) {
                case "ICCBased" where CGPDFArrayGetCount(array) >= 2:
                    var stream: CGPDFStreamRef?
                    if CGPDFArrayGetStream(array, 1, &stream), let stream,
                       let icc = CGPDFStreamGetDictionary(stream) {
                        var n: CGPDFInteger = 0
                        if CGPDFDictionaryGetInteger(icc, "N", &n) { return Int(n) }
                    }
                case "CalGray", "DeviceGray": return 1
                case "CalRGB", "DeviceRGB": return 3
                default: break
                }
            }
        }
        // Soft masks often omit ColorSpace and are a single gray channel.
        return 1
    }

    private static func applySoftMask(_ image: CGImage, dictionary: CGPDFDictionaryRef) -> CGImage? {
        var stream: CGPDFStreamRef?
        guard CGPDFDictionaryGetStream(dictionary, "SMask", &stream), let stream,
              let maskDict = CGPDFStreamGetDictionary(stream) else { return image }
        var format = CGPDFDataFormat.raw
        var maskWidth: CGPDFInteger = 0, maskHeight: CGPDFInteger = 0
        CGPDFDictionaryGetInteger(maskDict, "Width", &maskWidth)
        CGPDFDictionaryGetInteger(maskDict, "Height", &maskHeight)
        let widthForMask = maskWidth > 0 ? Int(maskWidth) : image.width
        let heightForMask = maskHeight > 0 ? Int(maskHeight) : image.height
        guard let copied = CGPDFStreamCopyData(stream, &format), format == .raw,
              let mask = bitmap(copied as Data, width: widthForMask, height: heightForMask, dictionary: maskDict)
        else { return image }
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let maskContext = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return image }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        maskContext.draw(mask, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let pixels = context.data?.bindMemory(to: UInt8.self, capacity: width * height * 4),
              let alpha = maskContext.data?.bindMemory(to: UInt8.self, capacity: width * height) else { return image }
        for i in 0..<(width * height) {
            let a = alpha[i]
            pixels[i * 4 + 3] = a
            if a < 255 {
                pixels[i * 4] = UInt8((Int(pixels[i * 4]) * Int(a) + 127) / 255)
                pixels[i * 4 + 1] = UInt8((Int(pixels[i * 4 + 1]) * Int(a) + 127) / 255)
                pixels[i * 4 + 2] = UInt8((Int(pixels[i * 4 + 2]) * Int(a) + 127) / 255)
            }
        }
        return context.makeImage()
    }

    private struct Placement {
        let png: Data
        let pdfRect: CGRect
        let rect: CGRect
    }

    private static func placements(in page: CGPDFPage, crop: CGRect, rotation: Int, points: CGSize,
                                   images: [String: Data], forms: [String: CGPDFStreamRef], depth: Int) -> [Placement] {
        guard let data = content(page) else { return [] }
        return placements(in: data, ctm: .identity, crop: crop, rotation: rotation, points: points,
                          images: images, forms: forms, depth: depth)
    }

    private static func placements(in data: Data, ctm start: CGAffineTransform, crop: CGRect, rotation: Int,
                                   points: CGSize, images: [String: Data], forms: [String: CGPDFStreamRef],
                                   depth: Int) -> [Placement] {
        guard depth < 6,
              let text = String(data: data, encoding: .isoLatin1) ?? String(data: data, encoding: .ascii)
        else { return [] }
        let tokens = tokenize(text)
        var ctm = start
        var stack = [CGAffineTransform]()
        var result = [Placement]()
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            if token == "q" {
                stack.append(ctm)
            } else if token == "Q" {
                ctm = stack.popLast() ?? start
            } else if token == "cm", index >= 6,
                      let a = Double(tokens[index - 6]), let b = Double(tokens[index - 5]),
                      let c = Double(tokens[index - 4]), let d = Double(tokens[index - 3]),
                      let e = Double(tokens[index - 2]), let f = Double(tokens[index - 1]) {
                ctm = CGAffineTransform(a: a, b: b, c: c, d: d, tx: e, ty: f).concatenating(ctm)
            } else if token == "Do", index >= 1, tokens[index - 1].hasPrefix("/") {
                let name = String(tokens[index - 1].dropFirst())
                let pdfRect = CGRect(x: 0, y: 0, width: 1, height: 1).applying(ctm)
                if let png = images[name], let rect = display(pdfRect, crop: crop, rotation: rotation, points: points) {
                    result.append(Placement(png: png, pdfRect: pdfRect, rect: rect))
                } else if let form = forms[name], let dictionary = CGPDFStreamGetDictionary(form) {
                    var format = CGPDFDataFormat.raw
                    if let copied = CGPDFStreamCopyData(form, &format) {
                        var nested = ctm
                        var matrix: CGPDFArrayRef?
                        if CGPDFDictionaryGetArray(dictionary, "Matrix", &matrix), let matrix, CGPDFArrayGetCount(matrix) == 6 {
                            var values = [CGFloat](repeating: 0, count: 6)
                            for i in 0..<6 {
                                var number: CGPDFReal = 0
                                if CGPDFArrayGetNumber(matrix, i, &number) { values[i] = CGFloat(number) }
                            }
                            nested = CGAffineTransform(a: values[0], b: values[1], c: values[2], d: values[3],
                                                       tx: values[4], ty: values[5]).concatenating(ctm)
                        }
                        result.append(contentsOf: placements(in: copied as Data, ctm: nested, crop: crop,
                                                             rotation: rotation, points: points,
                                                             images: images, forms: forms, depth: depth + 1))
                    }
                }
            }
            index += 1
        }
        return result
    }

    private static func content(_ page: CGPDFPage) -> Data? {
        guard let dictionary = page.dictionary else { return nil }
        var stream: CGPDFStreamRef?
        if CGPDFDictionaryGetStream(dictionary, "Contents", &stream), let stream {
            var format = CGPDFDataFormat.raw
            return CGPDFStreamCopyData(stream, &format) as Data?
        }
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "Contents", &array), let array else { return nil }
        var data = Data()
        for i in 0..<CGPDFArrayGetCount(array) {
            var item: CGPDFStreamRef?
            guard CGPDFArrayGetStream(array, i, &item), let item else { continue }
            var format = CGPDFDataFormat.raw
            if let part = CGPDFStreamCopyData(item, &format) {
                data.append(part as Data)
                data.append(0x0a)
            }
        }
        return data.isEmpty ? nil : data
    }

    private static func tokenize(_ text: String) -> [String] {
        var tokens = [String]()
        var current = ""
        var literal = false
        for character in text {
            if literal {
                if character == ")" { literal = false }
                continue
            }
            if character == "(" { literal = true; continue }
            if character.isWhitespace || "[]{}<>".contains(character) {
                if !current.isEmpty { tokens.append(current); current = "" }
                continue
            }
            current.append(character)
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    private static func display(_ box: CGRect, crop: CGRect, rotation: Int, points: CGSize) -> CGRect? {
        let rect = box.standardized
        guard rect.width > 0, rect.height > 0, crop.insetBy(dx: -1, dy: -1).intersects(rect) else { return nil }
        let clipped = rect.intersection(crop)
        guard !clipped.isEmpty else { return nil }
        let displayed: CGRect
        switch rotation {
        case 0:
            displayed = CGRect(x: clipped.minX - crop.minX, y: crop.maxY - clipped.maxY,
                               width: clipped.width, height: clipped.height)
        case 90:
            displayed = CGRect(x: clipped.minY - crop.minY, y: clipped.minX - crop.minX,
                               width: clipped.height, height: clipped.width)
        case 180:
            displayed = CGRect(x: crop.maxX - clipped.maxX, y: clipped.minY - crop.minY,
                               width: clipped.width, height: clipped.height)
        default:
            displayed = CGRect(x: crop.maxY - clipped.maxY, y: crop.maxX - clipped.maxX,
                               width: clipped.height, height: clipped.width)
        }
        guard displayed.minX >= -1, displayed.minY >= -1,
              displayed.maxX <= points.width + 1, displayed.maxY <= points.height + 1 else { return displayed }
        return displayed
    }
}
