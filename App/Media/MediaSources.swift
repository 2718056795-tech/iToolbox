import SwiftUI
import Photos
import PhotosUI
import UniformTypeIdentifiers

struct MediaPicker: UIViewControllerRepresentable {
    let mode: MediaJob
    var maximum: Int = 0
    let onSelection: ([PHPickerResult]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration()
        configuration.filter = mode.isLive ? .livePhotos : (mode.inputType == .movie ? .videos : .images)
        configuration.selectionLimit = mode.multi ? maximum : 1
        if mode.multi { configuration.selection = .ordered }
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onSelection) }

    final class Coordinator: PHPickerViewControllerDelegate {
        let didChoose: ([PHPickerResult]) -> Void
        init(_ onSelection: @escaping ([PHPickerResult]) -> Void) { didChoose = onSelection }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            didChoose(results)
        }
    }
}

enum MediaSources {
    static func documents(_ items: [ImportItem], in folder: URL, forArrangement: Bool = false) async throws -> [URL] {
        var paths = [URL]()
        var reserved = Set<String>()
        for item in items {
            do {
                let copy = try await item.copy(into: folder)
                guard forArrangement else { paths.append(copy.url); continue }
                // Only rename the private copy. Never use a provider-supplied
                // path as the destination, even if the extension is valid.
                let proposed = URL(fileURLWithPath: copy.name, isDirectory: false)
                let stem = (try? DocumentDisk.safe(proposed.stem)) ?? "Image \(paths.count + 1)"
                let ext = proposed.pathExtension.lowercased() == copy.url.pathExtension.lowercased()
                    ? proposed.pathExtension : copy.url.pathExtension
                let target = try DocumentDisk.available(folder, stem, ext, excluding: reserved, generated: true)
                try FileManager.default.moveItem(at: copy.url, to: target)
                reserved.insert(target.lastPathComponent.lowercased())
                paths.append(target)
            } catch is CancellationError { throw CancellationError() }
            catch { throw MediaFailure(item.describe(error)) }
        }
        return paths
    }

    static func photos(_ results: [PHPickerResult], job: MediaJob, in folder: URL,
                       startingAt: Int = 0) async throws -> [URL] {
        var files = [URL]()
        for result in results {
            try Task.checkCancellation()
            let provider = result.itemProvider
            let number = startingAt + files.count
            let path = folder.appendingPathComponent(job == .toPDF ? "Photo \(number + 1)" : String(number))
            let url: URL
            if job.isLive {
                url = try await pairedMovie(of: provider, at: path)
            } else {
                guard let type = provider.registeredTypeIdentifiers.compactMap({ UTType($0) })
                    .first(where: { $0.conforms(to: job.inputType) }) else {
                    throw MediaFailure("无法读取所选媒体的文件类型。")
                }
                // A cancelled iCloud request need not call its completion handler.
                let (stream, continuation) = AsyncThrowingStream<URL, Error>.makeStream()
                let progress = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { source, error in
                    do {
                        if let error { throw error }
                        guard let source else { throw MediaFailure("未能载入原件，请检查 iCloud 下载状态。") }
                        // The picker removes the source on return from this callback.
                        let ext = source.pathExtension.isEmpty ? type.preferredFilenameExtension ?? "dat" : source.pathExtension
                        let target = path.appendingPathExtension(ext)
                        try FileManager.default.copyItem(at: source, to: target)
                        if case .terminated = continuation.yield(target) {
                            try? FileManager.default.removeItem(at: target)
                        }
                        continuation.finish()
                    } catch { continuation.finish(throwing: error) }
                }
                continuation.onTermination = { reason in
                    if case .cancelled = reason { progress.cancel() }
                }
                var iterator = stream.makeAsyncIterator()
                guard let copy = try await iterator.next() else { throw CancellationError() }
                url = copy
            }
            guard !Task.isCancelled else {
                try? FileManager.default.removeItem(at: url)
                throw CancellationError()
            }
            files.append(url)
        }
        return files
    }

    private static func pairedMovie(of provider: NSItemProvider, at path: URL) async throws -> URL {
        let (photos, photoResult) = AsyncThrowingStream<PHLivePhoto, Error>.makeStream()
        let loading = provider.loadObject(ofClass: PHLivePhoto.self) { item, error in
            if let live = item as? PHLivePhoto {
                photoResult.yield(live)
                photoResult.finish()
            } else {
                photoResult.finish(throwing: error ?? MediaFailure("无法载入实况照片。若原件在 iCloud，请联网后重试。"))
            }
        }
        photoResult.onTermination = { reason in
            if case .cancelled = reason { loading.cancel() }
        }
        var iterator = photos.makeAsyncIterator()
        guard let live = try await iterator.next() else { throw CancellationError() }
        try Task.checkCancellation()
        guard let resource = PHAssetResource.assetResources(for: live).first(where: {
            $0.type == .pairedVideo || $0.type == .fullSizePairedVideo
        }) else { throw MediaFailure("该实况照片缺少配对视频，请先在相册中下载完整原件。") }

        // A Photos write has no cancellation handle. Stage it separately so leaving
        // the screen releases the request without deleting a file Photos is still writing.
        let temporary = try MediaFolder()
        defer { withExtendedLifetime(temporary) {} }
        let staged = temporary.url.appendingPathComponent("配对视频.mov")
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let (movies, movieResult) = AsyncThrowingStream<URL, Error>.makeStream()
        PHAssetResourceManager.default().writeData(for: resource, toFile: staged, options: options) { [temporary] error in
            defer { withExtendedLifetime(temporary) {} }
            if let error {
                movieResult.finish(throwing: MediaFailure("无法读取实况照片的配对视频。若原件在 iCloud，请联网后重试。\(error.localizedDescription)"))
            } else {
                movieResult.yield(staged)
                movieResult.finish()
            }
        }
        var movieIterator = movies.makeAsyncIterator()
        guard let copy = try await movieIterator.next() else { throw CancellationError() }
        try Task.checkCancellation()
        let url = path.appendingPathExtension("mov")
        try FileManager.default.moveItem(at: copy, to: url)
        return url
    }
}
