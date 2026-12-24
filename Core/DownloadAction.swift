import Foundation

/// Decide what can run on the entire selection. A video action must never
/// silently substitute the first movie from a multi-item selection.
enum DownloadAction: String, CaseIterable, Sendable {
    case gif = "视频转 GIF"
    case transcribe = "转写语音"
    case captions = "提取画面字幕"
    case audio = "提取音频"
    case recognize = "批量识字"
    case pdf = "多图转 PDF"
    case drive = "发送到无线 U 盘"

    static func choices(for links: [MediaLink], hasTransportStream: Bool) -> [Self] {
        guard let first = links.first else { return [] }
        var result = [Self]()
        if links.allSatisfy({ $0.kind == .image }) {
            if links.count <= ImageTextBatch.limit { result.append(.recognize) }
            result.append(.pdf)
        } else if links.count == 1 && !hasTransportStream {
            result.append(.gif)
            if first.canTranscribe { result.append(.transcribe) }
            result.append(.captions)
            if first.canTranscribe { result.append(.audio) }
        }
        if links.count <= DriveRequest.countLimit { result.append(.drive) }
        return result
    }
}
