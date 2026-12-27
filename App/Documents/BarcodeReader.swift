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
        if standard.revision != VNDetectBarcodesRequestRevision1,
           VNDetectBarcodesRequest.supportedRevisions.contains(VNDetectBarcodesRequestRevision1) {
            let compatible = VNDetectBarcodesRequest()
            compatible.revision = VNDetectBarcodesRequestRevision1
            requests.append(compatible)
        }
        #if targetEnvironment(simulator)
        // Virtualized simulators can only compile the detector for CPU. Start
        // with revision 1 before attempting to load the newer detection model.
        requests.reverse()
        for request in requests { request.usesCPUOnly = true }
        #endif
        return requests
    }

    private static func detect(_ image: CGImage, progress: Progress) throws
        -> (codes: [BarcodeReport.Code], unreadable: Int) {
        var failure: Error?
        var unreadable: Int?
        for request in requests() {
            try PDFProcessor.check(progress)
            do {
                try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                try PDFProcessor.check(progress)
                failure = error
                continue
            }
            try PDFProcessor.check(progress)
            // Vision uses a lower-left origin. Use one complete result per
            // page, preserving physically distinct labels with equal payloads.
            let found = (request.results ?? []).sorted { a, b in
                if a.boundingBox.maxY == b.boundingBox.maxY {
                    return a.boundingBox.minX < b.boundingBox.minX
                }
                return a.boundingBox.maxY > b.boundingBox.maxY
            }
            // One symbol can decode many times. A second label with the same
            // payload stays when its box does not cover the first mark.
            var kept = [VNBarcodeObservation]()
            for item in found {
                let repeated = kept.contains { prior in
                    prior.symbology == item.symbology
                        && prior.payloadStringValue == item.payloadStringValue
                        && BarcodeOverlap.sameMark(prior.boundingBox, item.boundingBox)
                }
                if !repeated { kept.append(item) }
            }
            let codes = kept.compactMap { item in
                BarcodeReport.Code(format: name(item.symbology), text: item.payloadStringValue,
                                   data: item.payloadData)
            }
            if !codes.isEmpty { return (codes, kept.count - codes.count) }
            // A failed model load can also return an empty result. Retry
            // unreadable observations, retaining a genuine blank page as 0.
            unreadable = max(unreadable ?? 0, kept.count)
        }
        if let unreadable { return ([], unreadable) }
        throw failure ?? DocumentIssue.invalid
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
                        guard let photo = try Imaging.decode(input, edge: 3200).cgImage else {
                            throw DocumentIssue.invalid
                        }
                        image = photo
                    }
                    let result = try detect(image, progress: progress)
                    do {
                        try report.append(source: file.lastPathComponent, page: file.isPDF || pageCount > 1 ? index + 1 : nil,
                                          codes: result.codes, unreadable: result.unreadable)
                    } catch { throw limit }
                }
                progress.completedUnitCount += 1
            }
        }
        guard report.count > 0 else {
            throw DocumentIssue("未读到二维码或条码。请裁出清晰、完整的码并保留周围白边。",
                                "No readable codes. Crop around a clear, complete code and keep the white border.")
        }
        try PDFProcessor.check(progress)
        let output = try DocumentDisk.available(folder, "Codes", "txt")
        let content = report.text(empty: tr("未检测到码", "No code detected"),
                                  unreadable: tr("无法解码", "Unreadable"))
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

    private static func name(_ symbology: VNBarcodeSymbology) -> String {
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
    @State private var copied: String?

    var body: some View {
        List {
            ForEach(report.sheets.indices, id: \.self) { index in
                let sheet = report.sheets[index]
                Section(sheet.title) {
                    if sheet.codes.isEmpty && sheet.unreadable == 0 {
                        Text(tr("未检测到码", "No code detected")).foregroundStyle(.secondary)
                    }
                    ForEach(sheet.codes.indices, id: \.self) { offset in
                        row(sheet.codes[offset], key: "\(index)-\(offset)")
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

    private func row(_ code: BarcodeReport.Code, key: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(code.label).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button {
                    // Codes may contain private links, passwords or identifiers.
                    UIPasteboard.general.setItems([["public.utf8-plain-text": code.payload]],
                                                  options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    copied = key
                } label: {
                    Label(copied == key ? tr("已复制", "Copied") : tr("复制", "Copy"),
                          systemImage: copied == key ? "checkmark" : "doc.on.doc")
                        .frame(minHeight: 44)
                }.buttonStyle(.borderless)
            }
            Text(verbatim: code.payload).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}
