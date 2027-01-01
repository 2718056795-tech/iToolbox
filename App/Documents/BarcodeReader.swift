import CoreImage
#if targetEnvironment(simulator)
import CoreML
#endif
import PDFKit
import SwiftUI
import Vision

enum BarcodeReader {
    private static var limit: DocumentIssue {
        DocumentIssue(
            "一次最多读取 200 页、2048 个码或 4 MB 内容，请分批处理。",
            "Process up to 200 pages, 2048 codes or 4 MB of payloads per batch.")
    }

    private static func requests() -> [VNDetectBarcodesRequest] {
        let standard = VNDetectBarcodesRequest()
        var requests = [standard]
        // Retain a fallback for CPU-only simulators without assuming the
        // oldest Vision revision still ships in the installed SDK/runtime.
        if let earliest = VNDetectBarcodesRequest.supportedRevisions.first, earliest != standard.revision {
            let compatible = VNDetectBarcodesRequest()
            compatible.revision = earliest
            requests.append(compatible)
        }
        #if targetEnvironment(simulator)
        // Virtualized simulators can only compile the detector for CPU. Start
        // with the oldest supported revision before trying the current one.
        requests.reverse()
        for request in requests {
            guard let stages = try? request.supportedComputeStageDevices else { continue }
            for (stage, devices) in stages {
                for device in devices {
                    guard case .cpu = device else { continue }
                    request.setComputeDevice(device, for: stage)
                    break
                }
            }
        }
        #endif
        return requests
    }

    struct Detection {
        var codes = [BarcodeReport.Code]()
        var unreadable = 0
        var requestFailed = false
        var usedFallback = false
    }

    private static func vision(_ image: CGImage, _ request: VNDetectBarcodesRequest) throws -> [VNBarcodeObservation] {
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        guard let observations = request.results else { throw DocumentIssue.invalid }
        return observations
    }

    static func code(from observation: VNBarcodeObservation, liveText: String? = nil) -> BarcodeReport.Code? {
        // Keep the original spelling, including leading zeros. A live item
        // can lack text even when its underlying observation has a payload.
        let text = liveText?.isEmpty == false ? liveText : observation.payloadStringValue
        return BarcodeReport.Code(format: name(observation.symbology), text: text, data: observation.payloadData)
    }

    static func detect(_ image: CGImage, progress: Progress,
                       perform: (CGImage, VNDetectBarcodesRequest) throws -> [VNBarcodeObservation] = vision) throws -> Detection {
        var result = Detection()
        var pending = [String: Int]()
        for request in requests() {
            try PDFProcessor.check(progress)
            let observations: [VNBarcodeObservation]
            do {
                observations = try perform(image, request)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try PDFProcessor.check(progress)
                result.requestFailed = true
                continue
            }
            try PDFProcessor.check(progress)
            guard observations.count <= BarcodeReport.maxCodes else { throw limit }
            // Keep a single complete pass. Equal values on different labels are distinct.
            let found = observations.sorted { a, b in
                if a.boundingBox.maxY == b.boundingBox.maxY {
                    return a.boundingBox.minX < b.boundingBox.minX
                }
                return a.boundingBox.maxY > b.boundingBox.maxY
            }
            let readings = found.compactMap { item -> BarcodeReport.Reading? in
                guard let code = Self.code(from: item) else { return nil }
                let box = item.boundingBox
                let w = CGFloat(image.width), h = CGFloat(image.height)
                let bounds = CGRect(x: box.minX * w, y: (1 - box.maxY) * h,
                                    width: box.width * w, height: box.height * h)
                return BarcodeReport.Reading(code: code, bounds: bounds)
            }
            if !readings.isEmpty {
                // A second scanline on a readable label is not an unreadable code.
                result.unreadable = found.count - readings.count
                result.codes = try physicalCodes(readings, in: image, progress: progress)
                return result
            }
            // Repeated attempts may observe the same unreadable code. A QR
            // recovered later must never cancel out an unreadable EAN, etc.
            var missed = [String: Int]()
            for item in found { missed[name(item.symbology), default: 0] += 1 }
            pending.merge(missed, uniquingKeysWith: max)
        }
        try fallback(image, progress: progress, result: &result)
        for code in result.codes { pending[code.format, default: 0] -= 1 }
        pending["QR"] = max(pending["QR"] ?? 0, result.unreadable)
        result.unreadable = pending.values.reduce(0) { $0 + max(0, $1) }
        return result
    }

    private static let software = CIContext(options: [.useSoftwareRenderer: true, .cacheIntermediates: false])

    static func physicalCodes(_ readings: [BarcodeReport.Reading], in image: CGImage,
                              progress: Progress) throws -> [BarcodeReport.Code] {
        do {
            return try BarcodeReport.physicalCodes(
                readings, width: image.width, height: image.height,
                pixels: { try grayscale(image, progress: progress) },
                check: { try PDFProcessor.check(progress) })
        } catch BarcodeReport.Limit.exceeded {
            throw limit
        }
    }

    private static func grayscale(_ image: CGImage, progress: Progress) throws -> [UInt8] {
        try PDFProcessor.check(progress)
        let width = image.width, height = image.height
        guard (1...Code128Reader.maxEdge).contains(width), (1...Code128Reader.maxEdge).contains(height)
        else { throw DocumentIssue.invalid }
        // One byte per pixel, bounded to 3200². Composite transparent pixels on white.
        var pixels = [UInt8](repeating: 255, count: width * height)
        try pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw DocumentIssue.invalid }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        try PDFProcessor.check(progress)
        return pixels
    }

    private static func fallback(_ image: CGImage, progress: Progress, result: inout Detection) throws {
        try PDFProcessor.check(progress)
        let width = image.width, height = image.height
        guard (1...Code128Reader.maxEdge).contains(width), (1...Code128Reader.maxEdge).contains(height)
        else { throw DocumentIssue.invalid }
        var labels = [(x: CGFloat, y: CGFloat, code: BarcodeReport.Code)]()
        if let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: software,
                                     options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) {
            let features = detector.features(in: CIImage(cgImage: image))
            guard features.count <= BarcodeReport.maxCodes else { throw limit }
            for feature in features {
                guard let qr = feature as? CIQRCodeFeature,
                      let code = BarcodeReport.Code(format: "QR", text: qr.messageString, data: nil) else {
                    result.unreadable += 1
                    continue
                }
                // Core Image measures from the bottom, scanlines from the top.
                labels.append((qr.bounds.minX, CGFloat(height) - qr.bounds.maxY, code))
            }
        } else {
            result.requestFailed = true
        }
        try PDFProcessor.check(progress)
        let pixels = try grayscale(image, progress: progress)
        do {
            let lines = try Code128Reader.scan(pixels, width: width, height: height) {
                try PDFProcessor.check(progress)
            }
            guard lines.count <= BarcodeReport.maxCodes - labels.count else { throw limit }
            for line in lines {
                if let code = BarcodeReport.Code(format: "Code 128", text: String(decoding: line.bytes, as: UTF8.self),
                                                 data: Data(line.bytes)) {
                    labels.append((CGFloat(line.x), CGFloat(line.y), code))
                }
            }
        } catch BarcodeReport.Limit.exceeded {
            throw limit
        }
        try PDFProcessor.check(progress)
        result.codes = labels.sorted { ($0.y, $0.x) < ($1.y, $1.x) }.map { $0.code }
        result.usedFallback = !labels.isEmpty
    }

    static func run(_ files: [URL], in folder: URL, progress: Progress) throws -> DocumentProduct {
        try PDFProcessor.check(progress)
        guard !files.isEmpty else { throw DocumentIssue.invalid }
        guard files.count <= BarcodeReport.maxSheets else { throw limit }
        // Only hold one image and one PDF at a time. Count pages first so progress
        // cannot appear complete while another multipage file is still being decoded.
        var total = 0
        var lengths = [Int]()
        for file in files {
            try PDFProcessor.check(progress)
            let pages: Int
            if file.isPDF {
                pages = try PDFProcessor.openForCopying(file).pageCount
            } else {
                guard file.isPhoto else { throw DocumentIssue.invalid }
                pages = try ImageFileSource.documentPages([file], limit: BarcodeReport.maxSheets).count
            }
            guard pages <= BarcodeReport.maxSheets - total else { throw limit }
            total += pages
            lengths.append(pages)
        }
        progress.totalUnitCount = Int64(total + 1)
        progress.completedUnitCount = 0
        var report = BarcodeReport()
        for (file, pageCount) in zip(files, lengths) {
            try PDFProcessor.check(progress)
            let document = file.isPDF ? try PDFProcessor.openForCopying(file) : nil
            if let document, document.pageCount != pageCount { throw DocumentIssue.invalid }
            for index in 0..<pageCount {
                try PDFProcessor.check(progress)
                try autoreleasepool {
                    let image: CGImage
                    if let document {
                        guard let source = document.page(at: index) else { throw PDFProcessor.Failure.missingPage(index + 1) }
                        try PDFWordVisibility.checkOverlays(source, index: index)
                        guard let ref = source.pageRef,
                              let page = PDFRaster.preview.render(ref)
                        else { throw PDFProcessor.Failure.render(index + 1) }
                        image = page
                    } else {
                        let input = ImageFileSource.Page(file: file, index: index, count: pageCount)
                        guard let photo = try Imaging.decode(input, edge: Code128Reader.maxEdge).cgImage else {
                            throw DocumentIssue.invalid
                        }
                        image = photo
                    }
                    let result = try detect(image, progress: progress)
                    do {
                        try report.append(source: file.lastPathComponent, page: file.isPDF || pageCount > 1 ? index + 1 : nil,
                                          codes: result.codes, unreadable: result.unreadable,
                                          requestFailed: result.requestFailed, usedFallback: result.usedFallback)
                    } catch { throw limit }
                }
                progress.completedUnitCount += 1
            }
        }
        try PDFProcessor.check(progress)
        guard report.count > 0 else {
            if report.sheets.contains(where: { $0.requestFailed }) {
                throw DocumentIssue("未读到二维码或条码。部分识别请求失败，请重试。",
                                    "No readable codes. Some scanning requests failed. Please retry.")
            }
            throw DocumentIssue("未读到二维码或条码。请裁出清晰、完整的码并保留周围白边。",
                                "No readable codes. Crop around a clear, complete code and keep the white border.")
        }
        return try write(report, in: folder, progress: progress)
    }

    nonisolated static func cameraResult(_ code: BarcodeReport.Code, in folder: URL,
                                         progress: Progress) async throws -> DocumentProduct {
        try PDFProcessor.check(progress)
        var report = BarcodeReport()
        do { try report.append(source: tr("相机", "Camera"), page: nil, codes: [code]) }
        catch { throw limit }
        return try write(report, in: folder, progress: progress)
    }

    private static func write(_ report: BarcodeReport, in folder: URL, progress: Progress) throws -> DocumentProduct {
        let output = try DocumentDisk.available(folder, "Codes", "txt")
        let content = report.text(empty: tr("未检测到码", "No code detected"),
                                  unreadable: tr("无法解码", "Unreadable"),
                                  failed: tr("识别请求失败，请重试", "Scan request failed. Please retry."))
        let bytes = Data(content.utf8)
        try bytes.write(to: output, options: [.withoutOverwriting, .completeFileProtection])
        do {
            guard try Data(contentsOf: output) == bytes else { throw DocumentIssue.write }
            try PDFProcessor.check(progress)
        } catch {
            DocumentDisk.clean(output)
            throw error
        }
        progress.completedUnitCount += 1
        return DocumentProduct(files: [output], barcodes: report)
    }

    static func name(_ symbology: VNBarcodeSymbology) -> String {
        switch symbology {
        case .qr: return "QR"
        case .microQR: return "Micro QR"
        case .code128: return "Code 128"
        case .code39: return "Code 39"
        case .code93: return "Code 93"
        case .ean13: return "EAN-13"
        case .ean8: return "EAN-8"
        case .upce: return "UPC-E"
        case .pdf417: return "PDF417"
        case .dataMatrix: return "Data Matrix"
        case .aztec: return "Aztec"
        default: return symbology.rawValue.replacingOccurrences(of: "VNBarcodeSymbology", with: "")
        }
    }
}

struct BarcodeResults: View {
    let report: BarcodeReport
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var copied: String?

    var body: some View {
        List {
            if report.count > 0 {
                BarcodeWorkbookAction(report: report)
            }
            ForEach(report.sheets.indices, id: \.self) { index in
                let sheet = report.sheets[index]
                Section(sheet.title) {
                    if sheet.requestFailed {
                        Label(tr("部分识别请求失败，结果可能不完整。", "Some scan requests failed. Results may be incomplete."),
                              systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    } else if sheet.codes.isEmpty && sheet.unreadable == 0 {
                        Text(tr("未检测到码", "No code detected")).foregroundStyle(.secondary)
                    }
                    if sheet.usedFallback {
                        Text(tr("备用识别 · 二维码和 Code 128", "Fallback scan · QR and Code 128"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(sheet.codes.indices, id: \.self) { offset in
                        row(sheet.codes[offset], key: "\(index)-\(offset)", number: offset + 1)
                    }
                    if sheet.unreadable > 0 {
                        Label(tr("无法解码", "Unreadable") + " × \(sheet.unreadable)",
                              systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    }
                }
            }
        }
        .accessibilityIdentifier("codes-results")
    }

    private func row(_ code: BarcodeReport.Code, key: String, number: Int) -> some View {
        let header = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout())
        return VStack(alignment: .leading, spacing: 6) {
            header {
                Text(code.label).font(.subheadline).foregroundStyle(.secondary)
                if !textSize.isAccessibilitySize { Spacer() }
                Button {
                    // Codes may contain private links, passwords or identifiers.
                    UIPasteboard.general.setItems([["public.utf8-plain-text": code.payload]],
                                                  options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    copied = key
                } label: {
                    Label(copied == key ? tr("已复制", "Copied") : tr("复制", "Copy"),
                          systemImage: copied == key ? "checkmark" : "doc.on.doc")
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityValue(tr("本页第 \(number) 个码，\(code.label)", "Code \(number) on this page, \(code.label)"))
                .accessibilityHint(tr("仅复制到本机，两分钟后过期。", "Copies to this device only for two minutes."))
            }
            Text(verbatim: code.payload)
                .monospacedDigit().speechSpellsOutCharacters(code.isDigitsOnly)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .privacySensitive()
        }
    }
}
