import SwiftUI

/// Retain the working folders for the destination's whole lifetime. A download
/// stays available on return and never needs to be fetched or picked again.
struct DownloadedFile {
    let file: MediaFile
    let folder: MediaFolder
}

struct DownloadDestination: Hashable {
    private let id = UUID()
    let action: DownloadAction
    let files: [DownloadedFile]

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    @MainActor @ViewBuilder var view: some View {
        if let first = files.first {
            switch action {
            case .gif:
                VideoGIFWorkspace(download: first).navigationTitle(MediaJob.videoGIF.rawValue)
            case .transcribe:
                NoteWorkspace(movie: first)
            case .captions:
                NoteWorkspace(movie: first, screenText: true)
            case .recognize:
                NoteWorkspace(images: files)
            case .drive:
                DriveView(downloads: files)
            case .pdf, .audio:
                let job: MediaJob = action == .pdf ? .toPDF : .audio
                MediaWorkbench(mode: job, downloads: files) { EmptyView() }.navigationTitle(job.rawValue)
            }
        }
    }
}

extension DownloadAction {
    var icon: String {
        switch self {
        case .gif: return MediaJob.videoGIF.icon
        case .transcribe: return "waveform"
        case .captions: return "captions.bubble"
        case .recognize: return "text.viewfinder"
        case .pdf: return MediaJob.toPDF.icon
        case .audio: return "music.note"
        case .drive: return "externaldrive.connected.to.line.below"
        }
    }
}
