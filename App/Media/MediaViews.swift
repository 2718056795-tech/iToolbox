import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct CompressionView: View {
    @State private var mode = MediaJob.imageSize
    var body: some View {
        MediaWorkbench(mode: mode) {
            Picker("原件类型", selection: $mode) {
                Text("图片").tag(MediaJob.imageSize)
                Text("视频").tag(MediaJob.movieSize)
            }
            .pickerStyle(.segmented)
        }
        .id(mode)
        .navigationTitle("按大小压缩")
    }
}

struct MediaConversionView: View {
    var body: some View {
        List {
            #if DEBUG && targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("-itb-media-fixture") {
                MediaOperationSample()
            }
            #endif
            Section("图片") {
                links([.cutout, .jpg, .png, .rename])
            }
            Section("实况照片与视频") {
                links([.liveMovie, .liveGIF, .audio])
            }
        }
        .toolboxList()
        .navigationTitle("媒体转换")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func links(_ jobs: [MediaJob]) -> some View {
        ForEach(jobs, id: \.self) { job in
            NavigationLink {
                job.destination
            } label: {
                Label(job.rawValue, systemImage: job.icon)
            }
            .accessibilityIdentifier("media-" + job.rawValue)
        }
    }
}

enum MediaJob: String {
    case imageSize = "压缩图片", movieSize = "压缩视频"
    case cutout = "主体抠图"
    case jpg = "图片转 JPG", png = "图片转 PNG"
    case toPDF = "多图转 PDF", fromPDF = "PDF 转图片", rename = "批量重命名图片"
    case liveMovie = "实况照片转视频", liveGIF = "实况照片转 GIF", audio = "视频提取音频"

    @MainActor var destination: some View {
        MediaWorkbench(mode: self) { EmptyView() }.navigationTitle(rawValue)
    }

    var icon: String {
        switch self {
        case .imageSize, .movieSize: return "arrow.down.right.and.arrow.up.left"
        case .cutout: return "person.crop.rectangle"
        case .jpg, .png: return "photo"
        case .toPDF, .fromPDF: return "doc.richtext"
        case .rename: return "character.cursor.ibeam"
        case .liveMovie, .liveGIF: return "livephoto"
        case .audio: return "waveform"
        }
    }

    var details: String {
        switch self {
        case .imageSize: return "逐步降低 JPG 质量和分辨率。动图只取首帧，透明区域填白。"
        case .movieSize: return "尝试将完整视频转为 MP4，必要时降低分辨率。耗时取决于视频长度，请保持前台。"
        case .cutout: return "在本机识别全部主体，保留原构图。可批量选择，动图只取静态画面。"
        case .jpg: return "支持 HEIC 等图片。导出首帧为 JPG，透明区域填白。长边最多 6144 像素。"
        case .png: return "支持 HEIC 等图片。导出首帧为 PNG，保留透明区域。长边最多 6144 像素。"
        case .toPDF: return "按选择顺序生成 PDF，每张图片一页。"
        case .fromPDF: return "按页导出 PNG，长边最多 2400 像素。只需部分页面时，在「PDF 工具」中选页后点底部的「更多 → PDF 转图片」。"
        case .rename: return "按选择顺序编号，保留原格式与文件元数据。"
        case .liveMovie: return "提取实况照片配对的视频，可能保留位置等元数据。"
        case .liveGIF: return "提取实况照片的动态画面，生成无声 GIF。"
        case .audio: return "将视频中的音轨导出为 M4A。"
        }
    }

    var isLive: Bool { self == .liveMovie || self == .liveGIF }
    var multi: Bool { self == .toPDF || self == .rename || self == .cutout }
    var compresses: Bool { self == .imageSize || self == .movieSize }
    var fileFormat: ImportFormat {
        switch self {
        case .audio, .movieSize: return .movies
        case .fromPDF: return .pdf
        default: return .images
        }
    }
    var inputType: UTType { fileFormat.contentTypes[0] }
}

struct MediaFailure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct MediaFile: Identifiable {
    let url: URL
    let bytes: Int64
    var selectionNumber: Int?
    var id: URL { url }
    var size: String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal) }

    init(_ url: URL) throws {
        self.url = url
        let amount = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard amount > 0 else { throw MediaFailure("文件为空，无法继续。") }
        bytes = Int64(amount)
    }
}

/// Keep input copies and exports out of Documents. In-flight operations retain their own folder.
final class MediaFolder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
}

@MainActor
private final class MediaSession: ObservableObject {
    @Published var inputs = [MediaFile]()
    @Published var outputs = [MediaFile]()
    @Published var busy = false
    @Published var failure: String?
    @Published var status = "正在处理…"
    @Published var importIssues = [String]()
    @Published var outputIssues = [String]()
    private var originals: MediaFolder?
    private(set) var exports: MediaFolder?
    private var work: Task<Void, Never>?

    func resetResults() {
        outputs = []
        exports = nil
        failure = nil
        outputIssues = []
    }

    struct Item {
        let index: Int
        let number: Int
    }

    func perform(importing: Bool, individually count: Int? = nil,
                 operation: @escaping (URL, Item?) async throws -> [URL]) {
        guard !busy else { return }
        resetResults()
        if importing {
            inputs = []
            originals = nil
            importIssues = []
        }
        status = "正在处理…"
        busy = true
        work = Task {
            defer {
                busy = false
                work = nil
            }
            do {
                let folder = try MediaFolder()
                var files = [MediaFile]()
                if let count {
                    // Keep the original selection numbers across failed imports
                    // and cutouts. One image at a time bounds decoded memory.
                    var issues = [String]()
                    for index in 0..<count {
                        if Task.isCancelled { break }
                        let number = importing ? index + 1 : inputs[index].selectionNumber ?? (index + 1)
                        let action = importing ? "正在导入" : "正在抠图"
                        status = "\(action) \(index + 1)/\(count)"
                        do {
                            let paths = try await operation(folder.url, Item(index: index, number: number))
                            // Cancellation may have arrived while returning to the main actor.
                            // Keep earlier successes, discard only this item's working copy.
                            if Task.isCancelled {
                                for path in paths where path.deletingLastPathComponent().path == folder.url.path {
                                    try? FileManager.default.removeItem(at: path)
                                }
                                break
                            }
                            guard let url = paths.first, paths.count == 1 else { throw MediaFailure("没有生成图片。") }
                            var file = try MediaFile(url)
                            file.selectionNumber = number
                            files.append(file)
                        } catch {
                            if Task.isCancelled { break }
                            issues.append("第 \(number) 张 · \(error.localizedDescription)")
                        }
                    }
                    if importing { importIssues = issues } else { outputIssues = issues }
                    if Task.isCancelled { failure = importing ? "已停止导入。" : "已停止抠图。" }
                } else {
                    let paths = try await operation(folder.url, nil)
                    try Task.checkCancellation()
                    files = try paths.map(MediaFile.init)
                }
                if importing {
                    inputs = files
                    originals = folder
                } else {
                    outputs = files
                    exports = folder
                }
            } catch {
                if !Task.isCancelled {
                    failure = error.localizedDescription
                }
            }
        }
    }

    func cancel() { work?.cancel() }
}

struct MediaWorkbench<Header: View>: View {
    let mode: MediaJob
    @ViewBuilder var header: () -> Header
    @StateObject private var session = MediaSession()
    @State private var photos = false
    @State private var documents: ImportRoute?
    @State private var share = false
    @State private var size = ""
    @State private var multiplier = 1_000_000
    @State private var prefix = "图片"
    @State private var background = SubjectBackground.clear
    @State private var lastBackground = SubjectBackground.clear
    @FocusState private var editing: Bool

    private var bytes: Int64? {
        guard let amount = Double(size.replacingOccurrences(of: ",", with: ".")),
              amount.isFinite, amount * Double(multiplier) >= 1,
              amount * Double(multiplier) <= 20_000_000_000 else { return nil }
        return Int64(amount * Double(multiplier))
    }

    private var safeName: String {
        String(prefix.components(separatedBy: CharacterSet(charactersIn: "/:\\")
            .union(.controlCharacters)).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
            .prefix(36))
    }

    var body: some View {
        Form {
            Section {
                header()
                if mode != .fromPDF {
                    Button { photos = true } label: { Label("从相册选择", systemImage: "photo.on.rectangle") }
                        .accessibilityIdentifier("media-photos")
                }
                if !mode.isLive {
                    Button { documents = .files } label: { Label("从文件选择", systemImage: "folder") }
                        .accessibilityValue(mode.fileFormat.label)
                        .accessibilityIdentifier("media-files")
                    ImportAlternatives(format: mode.fileFormat, route: $documents, receive: receive)
                }
                if !session.inputs.isEmpty {
                    LabeledContent("已选 \(session.inputs.count) 个文件",
                                   value: ByteCountFormatter.string(fromByteCount: session.inputs.reduce(0) { $0 + $1.bytes }, countStyle: .decimal))
                }
            } footer: {
                Text(mode.details)
            }
            .disabled(session.busy)
            if !session.importIssues.isEmpty {
                CutoutIssues(title: "未能导入", items: session.importIssues)
            }
            options.disabled(session.busy)
            Section {
                if session.busy {
                    HStack {
                        ProgressView()
                        Text(session.status).monospacedDigit()
                        Spacer()
                        Button("取消") { session.cancel() }
                    }
                } else {
                    Button(mode.compresses ? "开始压缩" : mode == .cutout ? "开始抠图" : "生成副本", action: generate)
                        .disabled(session.inputs.isEmpty || (mode.compresses && bytes == nil) ||
                                  (mode == .rename && safeName.isEmpty))
                        .accessibilityIdentifier("media-generate")
                }
                if let failure = session.failure {
                    Text(failure).foregroundStyle(.red)
                }
            } footer: {
                Text(mode == .cutout ? "原件不会改动。离开此页前，请将结果保存到相册或“文件”。" : "原件不会改动。离开此页前，请将需要的副本保存到“文件”。")
            }
            if !session.outputIssues.isEmpty {
                CutoutIssues(title: "未能抠图", items: session.outputIssues)
            }
            if !session.outputs.isEmpty {
                Section("实际输出") {
                    MediaSuccessLabel("已生成 \(session.outputs.count) 个文件")
                    if mode == .cutout, lastBackground != background {
                        Text("以下图片仍为\(lastBackground.rawValue)背景。再次抠图即可应用新背景。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let folder = session.exports, [.jpg, .png, .fromPDF, .cutout].contains(mode) {
                        SaveImagesButton(files: session.outputs, folder: folder)
                            .id(folder.url)
                    }
                    Button { share = true } label: { Label("保存或分享全部", systemImage: "square.and.arrow.up") }
                    ForEach(session.outputs) { output in
                        ShareLink(item: output.url) {
                            ResponsiveRow {
                                if mode == .cutout { CutoutThumbnail(url: output.url) }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(output.url.lastPathComponent)
                                    Text("\(output.size) · \(output.bytes) 字节")
                                        .monospacedDigit()
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
            }
        }
        .toolboxList()
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: size) { session.resetResults() }
        .onChange(of: multiplier) { session.resetResults() }
        .onChange(of: prefix) { session.resetResults() }
        .sheet(isPresented: $photos) {
            MediaPicker(mode: mode, onSelection: receivePhotos).ignoresSafeArea()
        }
        .modifier(DocumentImport(route: $documents, format: mode.fileFormat, multiple: mode.multi,
                                 issue: $session.failure, receive: receive))
        .sheet(isPresented: $share) { MediaShare(files: session.outputs.map(\.url)) }
        .onExitTool { session.cancel() }
    }

    private func generate() {
        editing = false
        let files = session.inputs
        let budget = bytes
        let name = safeName
        let job = mode
        let fill = background
        if job == .cutout { lastBackground = fill }
        session.perform(importing: false, individually: job == .cutout ? files.count : nil) { folder, item in
            let selection = item.map { [files[$0.index]] } ?? files
            return try await MediaProcessor.run(job, selection, budget, name, folder, background: fill)
        }
    }

    private func receivePhotos(_ results: [PHPickerResult]) {
        photos = false
        guard !results.isEmpty else { return }
        let job = mode
        session.perform(importing: true, individually: job == .cutout ? results.count : nil) { folder, item in
            let selection = item.map { [results[$0.index]] } ?? results
            return try await MediaSources.photos(selection, job: job, in: folder, startingAt: item?.number ?? 0)
        }
    }

    private func receive(_ items: [ImportItem]) {
        guard !items.isEmpty, mode.multi || items.count == 1 else {
            session.failure = items.isEmpty ? "没有收到文件，请重新选择。" : "请一次选择一份文件。"
            return
        }
        session.perform(importing: true, individually: mode == .cutout ? items.count : nil) { folder, item in
            try await MediaSources.documents(item.map { [items[$0.index]] } ?? items, in: folder)
        }
    }

    @ViewBuilder private var options: some View {
        if mode.compresses {
            Section {
                TextField("目标大小", text: $size)
                    .keyboardType(.decimalPad)
                    .focused($editing)
                Picker("单位", selection: $multiplier) {
                    Text("KB").tag(1_000)
                    Text("MB").tag(1_000_000)
                }.pickerStyle(.segmented)
            } footer: {
                Text("目标是文件大小上限。1 MB = 1000 KB，最多 20000 MB。未超过上限时保留原格式和元数据。")
            }
        } else if mode == .cutout {
            CutoutOptions(background: $background, input: session.inputs.first)
        } else if mode == .rename {
            Section {
                TextField("文件名前缀", text: $prefix).focused($editing)
            } footer: {
                Text("首个文件名为 \(safeName)_001，自动过滤路径字符。")
            }
        }
    }
}

struct MediaSuccessLabel: View {
    @Environment(\.dashboardMotionEnabled) private var motion
    @State private var revealed = false
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Label {
            Text(title).font(.subheadline.weight(.medium))
        } icon: {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .scaleEffect(motion && !revealed ? 0.75 : 1)
                .opacity(motion && !revealed ? 0.5 : 1)
        }
        .onAppear {
            withAnimation(motion ? .snappy(duration: 0.25) : nil) { revealed = true }
        }
    }
}

struct MediaShare: UIViewControllerRepresentable {
    let files: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: files, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
