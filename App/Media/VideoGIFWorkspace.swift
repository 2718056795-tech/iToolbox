import SwiftUI
import PhotosUI

@MainActor
private final class GIFSession: ObservableObject {
    struct Input {
        let folder: MediaFolder
        let file: MediaFile
        let poster: CGImage
        var trim: GIFTrim
    }

    struct Result: Identifiable {
        let folder: MediaFolder
        let file: MediaFile
        let clip: VideoGIF
        var id: URL { file.url }
    }

    @Published var input: Input?
    @Published var result: Result?
    @Published var savedResultID: URL?
    @Published var issue: String?
    @Published private(set) var status = ""
    @Published private(set) var progress: Progress?
    private var work: Task<Void, Never>?
    var busy: Bool { !status.isEmpty }

    private func run(_ title: String, operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        issue = nil
        status = title
        work = Task {
            defer { status = ""; work = nil; progress = nil }
            do {
                try Task.checkCancellation()
                try await operation()
            } catch {
                if !Task.isCancelled && !(error is CancellationError) { issue = error.localizedDescription }
            }
        }
    }

    func cancel() {
        work?.cancel()
        progress?.cancel()
    }

    func clear() {
        guard !busy else { return }
        input = nil
        result = nil
        savedResultID = nil
        issue = nil
    }

    func load(existing: MediaFolder? = nil, _ copy: @escaping (URL) async throws -> [URL]) {
        // Publish only once the replacement has an actual decodable frame.
        // A failed iCloud transfer must not erase the previous selection.
        run("正在读取视频") { [self] in
            let folder = try existing ?? MediaFolder()
            let files = try await copy(folder.url)
            guard files.count == 1, let url = files.first else { throw MediaFailure("请选择一个视频。") }
            try Task.checkCancellation()
            let file = try MediaFile(url)
            let duration = try await MediaVideo.gifDuration(url)
            let trim = try GIFTrim(seconds: duration)
            let poster = try await MediaVideo.gifPreview(url, at: 0)
            try Task.checkCancellation()
            input = Input(folder: folder, file: file, poster: poster, trim: trim)
            result = nil
        }
    }

    func generate() {
        guard let input else { return }
        run("正在生成 GIF") { [self] in
            let plan = try input.trim.plan()
            let tracking = Progress.discreteProgress(totalUnitCount: Int64(plan.frameCount + 1))
            progress = tracking
            let folder = try MediaFolder()
            let urls = try await MediaProcessor.run(.videoGIF, [input.file], nil, "", folder.url,
                                                     clip: plan, progress: tracking)
            try Task.checkCancellation()
            guard let url = urls.first else { throw MediaFailure("未生成动图，请重新选择片段。") }
            result = Result(folder: folder, file: try MediaFile(url), clip: plan)
        }
    }
}

struct VideoGIFWorkspace: View {
    var download: DownloadedFile? = nil
    @State private var loadedDownload = false
    @StateObject private var session = GIFSession()
    @State private var photos = false
    @State private var route: ImportRoute?
    @State private var share: GIFSession.Result?
    @State private var adjusting = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass

    private var inlineControls: Bool { typeSize.isAccessibilitySize || heightClass == .compact }
    private var showsActions: Bool { session.busy || (session.input != nil && (session.result == nil || adjusting)) }
    private var importingWithoutEditor: Bool { session.busy && session.input == nil }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if inlineControls {
                    ImportNotice(message: $session.issue)
                    if importingWithoutEditor { actions }
                }
                Group {
                    if let result = session.result, !adjusting {
                        output(result)
                    } else if let input = Binding($session.input) {
                        GIFEditor(url: input.wrappedValue.file.url, poster: input.wrappedValue.poster, trim: input.trim)
                            .id(input.wrappedValue.file.url)
                        if session.result != nil {
                            Button("查看上一次生成的 GIF") { adjusting = false }
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("gif-previous")
                        }
                    } else {
                        sourceOptions
                    }
                }
                .disabled(session.busy)
                if inlineControls && showsActions && !importingWithoutEditor {
                    actions
                }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if !inlineControls && session.issue != nil {
                ImportNotice(message: $session.issue)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(.regularMaterial)
            }
        }
        .toolboxBottomBar(visible: !inlineControls && showsActions) {
            actions
        }
        .background(ToolboxBackdrop())
        .tint(.toolboxTint)
        .navigationBarTitleDisplayMode(.inline)
        .loadedWorkspace(active: session.input != nil && download == nil, trashTitle: "清除当前视频",
                         trashIdentifier: "gif-trash",
                         back: { session.clear() },
                         trash: { session.clear() })
        .toolbar {
            if download != nil && session.input != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) { session.clear() } label: {
                        Image(systemName: "trash")
                    }
                    .tint(.red)
                    .disabled(session.busy)
                    .accessibilityLabel("清除当前视频")
                    .accessibilityIdentifier("gif-trash")
                }
            }
            if session.input != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("更换视频") {
                        Button("从相册选择", systemImage: "photo.on.rectangle") { photos = true }
                        Button("从文件选择", systemImage: "folder") { route = .files }
                        Button("按文件夹筛选", systemImage: "line.3.horizontal.decrease.circle") { route = .folder }
                    }.disabled(session.busy)
                }
            }
        }
        .modifier(DocumentImport(route: $route, format: .movies, multiple: false,
                                 issue: $session.issue, receive: receive))
        .sheet(isPresented: $photos) {
            MediaPicker(mode: .videoGIF) { results in
                photos = false
                guard !results.isEmpty else { return }
                session.load { try await MediaSources.photos(results, job: .videoGIF, in: $0) }
            }.ignoresSafeArea()
        }
        .sheet(item: $share) { result in MediaShare(files: [result.file.url], folder: result.folder) }
        .onChange(of: session.result?.id) { adjusting = false }
        .onAppear {
            guard !loadedDownload, let download else { return }
            loadedDownload = true
            session.load(existing: download.folder) { _ in [download.file.url] }
        }
        .onExitTool { session.cancel() }
    }

    @ViewBuilder private var actions: some View {
        if session.busy {
            let layout = inlineControls ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                if let progress = session.progress {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.status).font(.subheadline.weight(.medium))
                        WorkProgressView(progress: progress)
                    }
                } else {
                    HStack {
                        ProgressView()
                        Text(session.status).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                }
                Button {
                    session.cancel()
                } label: {
                    Text("取消").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
            }
        } else {
            Button(action: session.generate) {
                Label("生成 GIF", systemImage: "play.rectangle.on.rectangle")
                    .frame(maxWidth: .infinity, minHeight: 24)
            }
            .gifAction()
            .accessibilityIdentifier("gif-generate")
        }
    }

    private var sourceOptions: some View {
        Panel {
            Label("选择视频", systemImage: "film").font(.headline)
            Text(MediaJob.videoGIF.details).font(.subheadline).foregroundStyle(.secondary)
            Button { photos = true } label: {
                Label("从相册选择", systemImage: "photo.on.rectangle")
                    .frame(maxWidth: .infinity, minHeight: 24)
            }
            .gifAction()
            .accessibilityIdentifier("media-photos")
            Button { route = .files } label: {
                Label("从文件选择", systemImage: "folder")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .accessibilityValue(ImportFormat.movies.label)
            .accessibilityIdentifier("media-files")
            Divider()
            ImportAlternatives(format: .movies, route: $route, receive: receive)
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-itb-gif-fixture") {
                Button("载入测试视频") {
                    session.load { [try await MediaOperationSample.gifVideo(in: $0)] }
                }
                .accessibilityIdentifier("gif-fixture")
            }
            #endif
        }
    }

    private func receive(_ items: [ImportItem]) {
        guard items.count == 1 else { session.issue = "请一次选择一个视频。"; return }
        session.load { try await MediaSources.documents(items, in: $0) }
    }

    private func output(_ result: GIFSession.Result) -> some View {
        Panel {
            ResponsiveRow {
                MediaSuccessLabel("已生成 GIF")
                Spacer(minLength: 0)
                Text(result.file.size).font(.subheadline).foregroundStyle(.secondary)
            }
            GIFPlayback(url: result.file.url)
            Text("\(decimal(result.clip.duration, digits: 2)) 秒 · \(result.clip.frameCount) 帧 · 循环播放")
                .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                .accessibilityIdentifier("gif-output-summary")
            if session.savedResultID == result.id {
                MediaSuccessLabel("已保存 1 张图片到相册")
                    .accessibilityIdentifier("images-saved")
            } else {
                SaveImagesButton(files: [result.file], folder: result.folder) {
                    if session.result?.id == result.id { session.savedResultID = result.id }
                }
                .id(result.id)
            }
            Divider()
            ResponsiveRow {
                Button { adjusting = true } label: {
                    Label("调整片段", systemImage: "slider.horizontal.3").frame(minHeight: 44)
                }.accessibilityIdentifier("gif-adjust")
                Spacer(minLength: 4)
                Button { share = result } label: {
                    Label("保存到文件或分享", systemImage: "square.and.arrow.up").frame(minHeight: 44)
                }.accessibilityIdentifier("gif-share")
            }
            Text("再次生成、更换视频或离开前，请先保存需要的动图。原视频不会改动。")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

private extension View {
    func gifAction() -> some View {
        self.font(.body.weight(.semibold))
            .toolboxProminent().buttonBorderShape(.capsule)
            .controlSize(.large)
    }
}
