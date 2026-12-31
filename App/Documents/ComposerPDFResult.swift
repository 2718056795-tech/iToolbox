import SwiftUI
import UIKit

/// Snapshot the result and its proposed name. The comparison PDF is never an input.
struct ComposerPDFResult {
    private let file: URL
    private let jobs: [DocumentJob]
    private let name: String
    private let start: Int

    init?(_ product: DocumentProduct, published: DocumentRecord? = nil, name: String, start: Int = 1) {
        guard product.archiveFolder == nil, product.book == nil, product.tables.isEmpty,
              product.quality == nil, product.barcodes == nil,
              product.files.count == 1, product.files.first?.isPDF == true else { return nil }
        let files = published?.files ?? product.files
        guard files.count == 1, let file = files.first, file.isFileURL, file.isPDF else { return nil }
        self.file = file
        jobs = product.jobs
        self.name = published == nil ? name : ""
        self.start = start
    }

    private func stem() throws -> String? {
        try DocumentOutputName.base(name, files: [file], start: start)
    }

    func compression() throws -> DocumentLaunch {
        // The parent preview owns the job while the sheet is open. The new
        // DocumentSession applies the name when it makes its one input copy.
        DocumentLaunch(tool: .compress, files: [file], pdfStem: try stem())
    }

    func prepareShare() async throws -> PDFResultShare {
        defer { withExtendedLifetime(jobs) {} }
        try Task.checkCancellation()
        let base = try stem()
        let folder = try MediaFolder()
        let copy = try DocumentDisk.imported(file, into: folder.url, pdfStem: base)
        try Task.checkCancellation()
        try DocumentDisk.verify(copy)
        try Task.checkCancellation()
        return await PDFResultShare(url: copy, folder: folder)
    }
}

@MainActor final class PDFResultShare: Identifiable {
    let url: URL
    private var folder: MediaFolder?

    fileprivate init(url: URL, folder: MediaFolder) {
        self.url = url
        self.folder = folder
    }

    // Release on completion even if UIKit retains the dismissed controller.
    // Dropping an unpresented item also releases the folder automatically.
    func finish() { folder = nil }
}

struct PDFResultShareSheet: UIViewControllerRepresentable {
    let item: PDFResultShare

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [item.url], applicationActivities: nil)
        // An activity can finish reading after the sheet starts dismissing.
        // Keep its private copy alive through completion, including cancellation.
        controller.completionWithItemsHandler = { [item] _, _, _, _ in
            Task { @MainActor in item.finish() }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
