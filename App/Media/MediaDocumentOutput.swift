import Photos
import QuickLook
import SwiftUI

extension MediaResult {
    /// Sharing a draft must not publish a local record or rename the files
    /// still being previewed. Number a single shared page as part of its batch.
    func prepared(name: String, only selected: URL? = nil) async throws -> MediaResult {
        let base = stored ? nil : try DocumentOutputName.base(name, files: files.map(\.url))
        if base == nil && selected == nil { return self }
        let indices: [Int]
        if let selected {
            guard let index = files.firstIndex(where: { $0.url == selected }) else { throw DocumentIssue.invalid }
            indices = [index]
        } else {
            indices = Array(files.indices)
        }
        guard let base else {
            var result = self
            result.files = indices.map { files[$0] }
            return result
        }
        let staging = try MediaFolder()
        let copies = try indices.map { index in
            try Task.checkCancellation()
            let source = files[index]
            let suffix = files.count > 1 ? String(format: "-%03d", index + 1) : ""
            let url = try DocumentDisk.available(staging.url, base + suffix, source.url.pathExtension)
            try FileManager.default.copyItem(at: source.url, to: url)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
            guard try Int64(url.bytes()) == source.bytes else { throw DocumentIssue.write }
            return source.copied(to: url)
        }
        return MediaResult(folder: staging, files: copies)
    }
}

/// PDF conversion stays in the source form. Preview, Photos and sharing all
/// use the same batch, including its final names after saving a local copy.
struct MediaDocumentOutput: View {
    @ObservedObject var session: MediaSession
    let batch: MediaResult
    let format: DocumentTool
    @Binding var share: MediaResult?
    @State private var name = ""
    @State private var quick: URL?
    @State private var photosSaved = false
    @State private var photoError: String?
    @State private var access = PhotoExport.Access.available
    @Environment(\.scenePhase) private var phase

    private var urls: [URL] { batch.files.map(\.url) }
    private var images: Bool { format != .compose }

    var body: some View {
        Section {
            if session.exporting {
                ProgressView(tr("正在导出…", "Exporting…"))
            } else {
                MediaSuccessLabel(tr("已生成 \(batch.files.count) 个文件",
                                     batch.files.count == 1 ? "1 file created" : "\(batch.files.count) files created"))
            }
            if !batch.stored {
                DocumentNameField(name: $name, files: urls, identifier: images ? "pdf-images-name" : "media-pdf-name")
            }
            if images { photos }
            Button { shareFiles() } label: {
                Label(tr("保存或分享全部", "Save or Share All"), systemImage: "square.and.arrow.up")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("media-share")
            if batch.stored {
                let receipt = tr("已存入本地副本", "Saved in Local Copies")
                Label(receipt, systemImage: "checkmark")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(receipt)
                    .accessibilityIdentifier(images ? "pdf-images-stored" : "media-pdf-stored")
            } else {
                Button {
                    session.store(batch, name: name, format: format)
                } label: {
                    Label(tr("保存到本地副本", "Save in Local Copies"), systemImage: "folder.badge.plus")
                }
                .accessibilityIdentifier(images ? "pdf-images-store" : "media-pdf-store")
            }
            ForEach(batch.files) { output in
                row(output)
            }
        } header: {
            Text(batch.id == session.latestResultID ? tr("实际输出", "Output") : tr("先前的结果", "Previous results"))
        }
        .quickLookPreview($quick, in: urls)
        .onChange(of: phase, initial: true) { _, next in
            if images && next == .active { access = PhotoExport.access }
        }
    }

    private func row(_ output: MediaFile) -> some View {
        HStack {
            Button {
                if QLPreviewController.canPreview(output.url as NSURL) {
                    quick = output.url
                } else {
                    session.exportFailure = tr("系统无法预览此文件，仍可保存或分享。", "Preview unavailable. You can still save or share this file.")
                }
            } label: {
                HStack {
                    Thumbnail(url: output.url)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: output.url.lastPathComponent).lineLimit(3).truncationMode(.middle)
                        Text("\(output.size) · \(output.bytes) " + tr("字节", "bytes"))
                            .monospacedDigit().font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "eye").foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("media-preview")
            .accessibilityHint(tr("打开预览", "Open preview"))
            if batch.files.count > 1 {
                Button { shareFiles(only: output.url) } label: {
                    Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(tr("分享", "Share") + " " + output.url.lastPathComponent)
                .accessibilityIdentifier("media-share-file")
            }
        }
        .buttonStyle(.borderless)
    }

    private func shareFiles(only selection: URL? = nil) {
        let snapshot = name
        session.export(batch) {
            share = try await batch.prepared(name: snapshot, only: selection)
        }
    }

    @ViewBuilder private var photos: some View {
        if photosSaved {
            let receipt = tr("已保存 \(batch.files.count) 张图片到相册",
                             batch.files.count == 1 ? "1 image saved to Photos" : "\(batch.files.count) images saved to Photos")
            MediaSuccessLabel(receipt)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(receipt)
                .accessibilityIdentifier("images-saved")
        } else if access != .available {
            PhotoAccessHelp(access: access)
        } else {
            Button {
                let snapshot = name
                session.export(batch) {
                    photoError = nil
                    defer { access = PhotoExport.access }
                    let prepared = try await batch.prepared(name: snapshot)
                    defer { withExtendedLifetime(prepared.folder) {} }
                    do {
                        try await PhotoExport.requestAccess()
                        try await PhotoExport.save(prepared.files, as: .photo)
                        photosSaved = true
                    } catch {
                        photoError = error.localizedDescription
                    }
                }
            } label: {
                Label(tr("保存到相册", "Save to Photos"), systemImage: "square.and.arrow.down")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("images-save")
            if let photoError {
                Text(photoError).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("images-save-error")
            }
        }
    }
}
