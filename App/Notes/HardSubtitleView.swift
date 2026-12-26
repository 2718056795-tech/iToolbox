import SwiftUI
import PhotosUI

/// An input for the existing notes editor. File and photo pickers are
/// video-only, separate from the SRT/VTT picker on the same page.
struct HardSubtitleView: View {
    @ObservedObject var session: NotesSession
    var initialURL: URL? = nil
    @State private var area = ScreenCaptionReader.Area.bottom
    @State private var photos = false
    @State private var picking: ImportRoute?
    @State private var partial: ScreenCaptionReader.Reading?

    var body: some View {
        Panel {
            Label("提取画面字幕", systemImage: "captions.bubble.fill")
                .font(.headline)
                .accessibilityIdentifier("screen-captions")
            Text("在本机读取视频画面里的文字，生成时间轴和 SRT。无声视频也可以用。")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            areaChoice
            if let partial {
                Text(partial.interruption ?? "识别中断。")
                    .font(.subheadline).fixedSize(horizontal: false, vertical: true)
                Button("保留已识别的 \(partial.cues.count) 条字幕") {
                    do {
                        try session.setScreenCaptions(partial.cues, title: "画面字幕", partial: true)
                    } catch { session.message = error.localizedDescription }
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("screen-keep")
                Divider()
            }
            if partial != nil {
                Text("重新识别有结果后，才会替换上次识别的字幕。").font(.footnote).foregroundStyle(.secondary)
            }
            if let initialURL {
                Text(verbatim: initialURL.lastPathComponent)
                    .lineLimit(2).truncationMode(.middle).font(.subheadline)
                    .privacySensitive()
                action("识别这段视频", icon: "text.viewfinder") {
                    recognize { _ in initialURL }
                }
                .accessibilityIdentifier("screen-current")
            } else {
                action("从相册选视频", icon: "photo.on.rectangle") { photos = true }
                    .accessibilityIdentifier("screen-photos")
                Button { picking = .files } label: {
                    Label("从文件选视频", systemImage: "folder")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("screen-files")
                Button { picking = .folder } label: {
                    Label("按文件夹筛选视频", systemImage: "line.3.horizontal.decrease.circle")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("screen-video-folder")
            }
            Text("最长 30 分钟，每 0.5 秒取一帧。请保持前台。短句可能漏识别，画面里的其他文字也可能被读入，请核对字幕和时间。")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .modifier(DocumentImport(route: $picking, format: .movies, multiple: false,
                                 issue: $session.importIssue, receive: receive))
        .sheet(isPresented: $photos) {
            MediaPicker(mode: .videoGIF) { results in
                photos = false
                guard !results.isEmpty else { return }
                recognize { folder in
                    guard let movie = try await MediaSources.photos(results, job: .videoGIF, in: folder).first else {
                        throw MediaFailure("没能读取这段视频，请检查相册原件。")
                    }
                    return movie
                }
            }
            .ignoresSafeArea()
        }
    }

    private var areaChoice: some View {
        GlassTabs("字幕位置", selection: $area, options: ScreenCaptionReader.Area.allCases,
                  title: { $0.rawValue })
            .accessibilityIdentifier("screen-area")
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 24)
        }
        .toolboxProminent().buttonBorderShape(.capsule)
        .controlSize(.large)
    }

    private func receive(_ files: [ImportItem]) {
        guard files.count == 1, let item = files.first else {
            session.importIssue = "一次请选择一段视频。"
            return
        }
        recognize { folder in
            do { return try await item.copy(into: folder).url }
            catch { throw MediaFailure(item.describe(error)) }
        }
    }

    private func recognize(_ load: @escaping (URL) async throws -> URL) {
        let region = area
        session.run("正在识别画面字幕…") { progress in
            let folder = try MediaFolder()
            defer { withExtendedLifetime(folder) {} }
            let movie = try await load(folder.url)
            try Task.checkCancellation()
            let reading = try await ScreenCaptionReader.read(movie, area: region, progress: progress)
            if reading.interruption != nil {
                partial = reading
                return
            }
            try session.setScreenCaptions(reading.cues, title: "画面字幕", partial: false)
            partial = nil
        }
    }
}
