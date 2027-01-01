import PDFKit
import QuickLook
import SwiftUI

private extension LibraryReader {
    // A raw page raster omits annotations. Never let it reveal a covered page in a row.
    func thumbnail(_ url: URL, index: Int) -> UIImage? {
        autoreleasepool {
            guard !Task.isCancelled, let size = try? url.bytes(), size <= LibrarySearch.pdfByteLimit,
                  let document = try? PDFProcessor.openForCopying(url), let page = document.page(at: index),
                  (try? PDFTextVisibility.mayIndex(page)) == true, !Task.isCancelled,
                  let ref = page.pageRef, let image = PDFRaster.thumbnail.render(ref) else { return nil }
            return UIImage(cgImage: image)
        }
    }
}

struct LibraryThumbnail: View {
    let url: URL
    var index = 0
    @State private var image: UIImage?

    var body: some View {
        if url.isPDF {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                if let image { Image(uiImage: image).resizable().scaledToFit() }
                else { Image(systemName: "doc.richtext").foregroundStyle(.tint) }
            }
            .frame(width: 42, height: 54)
            .clipShape(.rect(cornerRadius: 6))
            .accessibilityHidden(true)
            .privacySensitive()
            .task(id: index) {
                image = nil
                let result = await LibraryReader.shared.thumbnail(url, index: index)
                if !Task.isCancelled { image = result }
            }
        } else {
            Thumbnail(url: url)
        }
    }
}

struct LibraryPDFPreview: View {
    @Environment(DocumentLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    let hit: LibrarySearch.Hit
    @State private var pdf: PDFDocument?
    @State private var failed = false

    private var page: Int {
        if case .body(_, let number) = hit.match { return number ?? 1 }
        return 1
    }

    var body: some View {
        NavigationStack {
            Group {
                if let pdf {
                    Pages(document: pdf, page: page)
                } else if failed {
                    ContentUnavailableView(tr("无法打开 PDF", "Unable to Open PDF"), systemImage: "doc.badge.ellipsis",
                        description: Text(tr("请检查文件是否完整或已锁定。", "Check whether the file is damaged or locked.")))
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(hit.file.id.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("完成", "Done")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if pdf != nil { PrintAction(url: hit.file.url, compact: true) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: hit.file.url).accessibilityIdentifier("share")
                }
            }
        }
        .task(id: hit.id) {
            guard pdf == nil else { return }
            let url = hit.file.url
            let document = await Task.detached(priority: .userInitiated) { PDFDocument(url: url) }.value
            guard !Task.isCancelled else { return }
            guard let document, !document.isLocked, document.pageCount > 0 else {
                failed = true
                return
            }
            pdf = document
            library.change(hit.id, .opened(Date()))
        }
    }

    private struct Pages: UIViewRepresentable {
        let document: PDFDocument
        let page: Int

        func makeUIView(context: Context) -> PDFView {
            let view = PDFView()
            view.backgroundColor = .secondarySystemBackground
            view.document = document
            view.autoScales = true
            // Jump only on initial presentation, after the view has its display bounds.
            if page > 1, let target = document.page(at: page - 1) {
                DispatchQueue.main.async { [weak view] in view?.go(to: target) }
            }
            return view
        }

        func updateUIView(_ view: PDFView, context: Context) {}
    }
}

struct LibraryBatchPreview: View {
    @Environment(DocumentLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    let batch: DocumentRecord
    @State private var quick: URL?
    @State private var wordSheet: WordSheet?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List(batch.entries) { file in
                Button {
                    if file.url.pathExtension.lowercased() == "docx" {
                        wordSheet = WordSheet(url: file.url)
                        library.change(file.id, .opened(Date()))
                        return
                    }
                    guard QLPreviewController.canPreview(file.url as NSURL) else {
                        error = tr("无法预览此格式，可直接分享文件。", "Preview unavailable. You can share this file.")
                        return
                    }
                    quick = file.url
                    library.change(file.id, .opened(Date()))
                } label: {
                    HStack {
                        LibraryThumbnail(url: file.url)
                        Text(verbatim: file.id.name).foregroundStyle(.primary)
                    }
                }
                .contextMenu { ShareLink(item: file.url) }
            }
            .navigationTitle(tr("整批 \(batch.names.count) 份", "Batch of \(batch.names.count)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("完成", "Done")) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(items: batch.files) {
                        Label(tr("分享整批", "Share Batch"), systemImage: "square.and.arrow.up")
                    }
                    .accessibilityIdentifier("share")
                }
            }
            .quickLookPreview($quick)
            .sheet(item: $wordSheet) { WordFullscreen(url: $0.url) }
            .problem($error)
        }
    }
}
