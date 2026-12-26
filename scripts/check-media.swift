import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif

/// Integration check for the application's real resolver, using only this repository's
/// synthetic files. No social accounts, live platform URLs, cookies or personal input.
@main
struct CheckMedia {
    static let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
    static let folder = "Docs/MediaCheck/"
    static let images = ["jpg", "png", "gif", "webp", "heic", "avif", "tif", "bmp"]
    static let videos = ["mp4", "mov", "m4v", "3gp", "3g2", "avi", "mkv", "webm"]

    static func main() async {
        do { try await verify() }
        catch { print(error.localizedDescription); exit(1) }
    }

    private static func verify() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.isEmpty || (args.count == 2 && args.first == "--live" &&
            args[1].range(of: #"^[a-f0-9]{40}$"#, options: .regularExpression) != nil) else {
            print("用法：bash scripts/check-media.sh [--live 已发布样本的完整提交号]")
            exit(2)
        }
        let online = !args.isEmpty
        let base = "https://raw.githubusercontent.com/2718056795-tech/iToolbox/" + (args.last ?? "dev") + "/"
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        let local: MediaResolver.Fetch = { url, _, destination in
            guard url.absoluteString.hasPrefix(base) else { throw LinkError.invalid }
            let relative = String(url.absoluteString.dropFirst(base.count))
            guard !relative.contains("..") else { throw LinkError.invalid }
            let data = try Data(contentsOf: root.appendingPathComponent(relative))
            if ["m3u8", "ts", "m4s"].contains(url.pathExtension) || url.lastPathComponent == "init.mp4" {
                return .page(data)
            }
            guard let type = MediaFormat.detect(data) else { throw LinkError.invalidFile }
            if let destination { try data.write(to: destination) }
            return .media(type)
        }
        let direct = (images + videos).map { ext -> String in
            switch ext {
            case "mov": return "Docs/Orbit.mov"
            case "mp4": return "UITests/Video/ITBCaptions.mp4"
            case "heic": return folder + "solid.heic"
            default: return folder + "orbit." + ext
            }
        }
        let paths = direct + [folder + "ts/playlist.m3u8", folder + "frag/playlist.m3u8"]
        var failures = 0
        for (index, path) in paths.enumerated() {
            do {
                let source = base + path
                let results = try await MediaResolver.resolve(source, fetch: online ? MediaTransfer.get : local)
                let kind: MediaKind = index < images.count ? .image : index < direct.count ? .video : .hls
                guard results.count == 1, let media = results.first, media.kind == kind else {
                    throw LinkError.invalidFile
                }
                let progress = Progress(totalUnitCount: -1)
                let output = try await MediaResolver.download(media, to: temp, index: index + 1, progress: progress,
                                                              fetch: online ? nil : local)
                let bytes = try Data(contentsOf: output)
                guard !bytes.isEmpty else { throw LinkError.invalidFile }
                if kind != .hls {
                    guard path.hasSuffix("." + output.pathExtension),
                          try bytes == Data(contentsOf: root.appendingPathComponent(path)) else {
                        throw LinkError.invalidFile
                    }
                    if kind == .video {
                        guard let type = MediaFormat.detect(bytes),
                              try type.validatesVideoContainer(at: output) else { throw LinkError.invalidFile }
                    }
                } else {
                    let ts = path.contains("/ts/")
                    let pieces = (ts ? [] : ["init.mp4"]) + (0..<4).map { "part-\($0)." + (ts ? "ts" : "m4s") }
                    guard progress.isFinished && progress.totalUnitCount == Int64(pieces.count) else {
                        throw HLSDownloadError.playlist
                    }
                    if ts && output.pathExtension == "mp4" {
                        #if canImport(AVFoundation)
                        let asset = AVURLAsset(url: output)
                        guard abs(try await asset.load(.duration).seconds - 4) < 0.1,
                              try await asset.loadTracks(withMediaType: .video).count == 1 else {
                            throw LinkError.invalidFile
                        }
                        #else
                        throw LinkError.invalidFile
                        #endif
                    } else {
                        let directory = root.appendingPathComponent(path).deletingLastPathComponent()
                        let original = try pieces.reduce(into: Data()) { combined, item in
                            try combined.append(Data(contentsOf: directory.appendingPathComponent(item)))
                        }
                        guard output.pathExtension == (ts ? "ts" : "mp4"), bytes == original else {
                            throw LinkError.invalidFile
                        }
                    }
                }
                print("通过  \(path) → \(output.pathExtension)  \(bytes.count) B")
            } catch {
                print("未通过  \(path)  \(error.localizedDescription)")
                failures += 1
            }
        }
        print("\(online ? "公开链接" : "本地回放")  \(paths.count - failures) / \(paths.count)")
        if failures > 0 { throw LinkError.invalidFile }
    }
}
