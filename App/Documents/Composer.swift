import ImageIO
import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

/// A Quick Look window, camera or system picker can cover the entire
/// composer without ending its session. Do not invalidate its file URLs
/// merely because SwiftUI temporarily stopped displaying the editor.
private final class DocumentJobs {
    var locations = [URL]()
    func dispose(after work: Task<Void, Never>? = nil) {
        let paths = locations
        locations.removeAll()
        guard !paths.isEmpty else { return }
        Task.detached(priority: .utility) {
            await work?.value
            for path in paths { DocumentDisk.clean(path) }
        }
    }
    deinit { dispose() }
}

@MainActor @Observable final class DocumentSession {
    var files: [URL] = []
    var preview: DocumentProduct?
    var failure: String?
    var progress = Progress(totalUnitCount: 1)
    var work: Task<Void, Never>?
    private let jobs = DocumentJobs()
    func start(_ operation: @escaping (URL, Progress) async throws -> Void) {
        guard work == nil else { return }
        progress = Progress(totalUnitCount: 1)
        work = Task {
            defer { work = nil }
            do {
                let folder = try DocumentDisk.job()
                jobs.locations.append(folder)
                try await operation(folder, progress)
            } catch is CancellationError {} catch { failure = error.localizedDescription }
        }
    }
    func load(_ urls: [URL]) {
        start { folder, _ in
            let imported = try await Self.copy(urls, folder)
            self.files += imported
        }
    }
    nonisolated static func copy(_ urls: [URL], _ folder: URL) async throws -> [URL] {
        try urls.map { url in
            try Task.checkCancellation()
            return try DocumentDisk.imported(url, into: folder)
        }
    }
    func receive(_ items: [ImportItem]) {
        start { folder, progress in
            // Each picker request has a different job directory. ZIP entries
            // share one namespace across all selections in this session.
            let names = Set(self.files.map { $0.lastPathComponent.lowercased() })
            let batch = try await Self.stage(items, in: folder, progress: progress, excluding: names)
            self.files += batch
        }
    }
    nonisolated static func stage(_ items: [ImportItem], in folder: URL, progress: Progress,
                                  excluding names: Set<String> = []) async throws -> [URL] {
        guard !items.isEmpty else { throw ImportFailure.unavailable }
        var reserved = names
        var files = [URL]()
        var complete = false
        defer {
            if !complete {
                for file in files { DocumentDisk.clean(file) }
            }
        }
        progress.totalUnitCount = Int64(items.count)
        for item in items {
            do {
                try PDFProcessor.check(progress)
                let copy = try await item.copy(into: folder)
                var moved = false
                defer { if !moved { DocumentDisk.clean(copy.url) } }
                let name = URL(fileURLWithPath: try DocumentDisk.safe(copy.name), isDirectory: false)
                let dst = try DocumentDisk.available(folder, name.stem, name.pathExtension, excluding: reserved)
                try FileManager.default.moveItem(at: copy.url, to: dst)
                moved = true
                files.append(dst)
                reserved.insert(dst.lastPathComponent.lowercased())
                progress.completedUnitCount += 1
            } catch is CancellationError { throw CancellationError() }
            catch { throw ImportFailure.message(item.describe(error)) }
        }
        try PDFProcessor.check(progress)
        complete = true
        return files
    }
    func finish() {
        work?.cancel()
        progress.cancel()
        jobs.dispose(after: work)
    }
    func loadPhotos(_ items: [PhotosPickerItem]) {
        start { folder, progress in
            self.files += try await Self.photos(items, folder, progress)
        }
    }
    nonisolated static func photos(_ items: [PhotosPickerItem], _ folder: URL, _ progress: Progress) async throws
        -> [URL]
    {
        var result = [URL]()
        progress.totalUnitCount = Int64(items.count)
        for (index, item) in items.enumerated() {
            try Task.checkCancellation()
            guard let data = try await item.loadTransferable(type: Data.self),
                let src = CGImageSourceCreateWithData(data as CFData, nil),
                let uti = CGImageSourceGetType(src), let ext = UTType(uti as String)?.preferredFilenameExtension
            else { throw DocumentIssue.invalid }
            let url = folder.appending(path: "Photo \(index+1).\(ext)")
            try data.write(to: url, options: .completeFileProtection)
            result.append(url)
            progress.completedUnitCount += 1
        }
        return result
    }
}
struct Composer: View {
    let launch: DocumentLaunch
    @State var session = DocumentSession()
    @State var step: DocumentStep
    @State private var scanPDF = true
    @State private var route: ImportRoute?
    @State var scanning = false
    @State private var didStart = false
    @State var picked = [PhotosPickerItem]()
    @State var custom = "1500"
    @State var showOutput = false
    @State var review = false
    @State private var pendingTableOutput: DocumentProduct?
    @State private var failedStep: Recipe.Interruption?
    @State private var retry: (Recipe.Interruption, DocumentStep)?
    @Environment(DocumentLibrary.self) var library
    @Environment(\.dismiss) var dismiss
    init(launch: DocumentLaunch) {
        self.launch = launch
        _step = State(
            initialValue: DocumentStep(
                tool: launch.tool, target: launch.tool == .compress ? 2_000_000 : 0,
                style: launch.tool == .filter ? .enhance : .original,
                wordMode: launch.tool == .word ? .mixed : nil))
    }
    var tool: DocumentTool { step.tool }
    private var sequenceStart: Int {
        if let last = launch.recipe?.steps.last, last.tool == .rename { return last.sequenceStart }
        return tool == .rename ? step.sequenceStart : 1
    }
    var defaultName: String {
        if let recipe = launch.recipe {
            if let last = recipe.steps.last, last.tool == .rename { return last.text }
            if let last = recipe.steps.last, [.oddEven, .unzip].contains(last.tool) { return "" }
            return recipe.name
        }
        if launch.scan { return "扫描文稿" }
        if [.unzip, .store, .word, .oddEven].contains(tool) { return "" }
        return tool == .rename ? "iToolbox" : tool.name
    }
    var target: Int {
        if launch.scan && !scanPDF { return 0 }
        if step.target >= 0 { return step.target }
        guard let n = Int(custom), (1...1_000_000).contains(n) else { return -1 }
        return n * 1000
    }
    var body: some View {
        @Bindable var session = session
        NavigationStack {
            List {
                input
                if launch.scan {
                    Picker("输出", selection: $scanPDF) {
                        Text("PDF").tag(true)
                        Text("PNG").tag(false)
                    }.pickerStyle(.segmented)
                }
                if let recipe = launch.recipe {
                    Section("步骤") { Text(recipe.summary).font(.subheadline) }
                } else {
                    options
                    ExtraOptions(step: $step, files: session.files)
                }
                if !session.files.isEmpty {
                    Section {
                        ForEach(session.files, id: \.self) { url in
                            HStack {
                                Thumbnail(url: url)
                                Text(url.lastPathComponent).lineLimit(2).truncationMode(.middle)
                                Spacer()
                                if url != session.files.first {
                                    Button {
                                        if let index = session.files.firstIndex(of: url), index > 0 {
                                            session.files.swapAt(index, index - 1)
                                        }
                                    } label: {
                                        Image(systemName: "arrow.up").frame(width: 44, height: 44).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.borderless).accessibilityLabel(tr("上移", "Move up"))
                                    .accessibilityIdentifier("up")
                                }
                            }
                        }.onMove { session.files.move(fromOffsets: $0, toOffset: $1) }
                            .onDelete { session.files.remove(atOffsets: $0) }
                    } header: {
                        HStack {
                            Text(tr("顺序", "Order") + " · \(session.files.count)")
                            Spacer()
                            EditButton()
                        }
                    }
                }
            }.disabled(session.work != nil)
                .scrollContentBackground(.hidden).background(ToolboxBackdrop())
                .navigationTitle(launch.scan ? "扫描文稿" : (launch.recipe?.name ?? tool.name)).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("关闭", "Close")) { dismiss() }.disabled(session.work != nil)
                    }
                }
                .safeAreaInset(edge: .bottom) { bottom }
                .modifier(DocumentImport(route: $route, format: tool.importFormat, multiple: true,
                                         issue: $session.failure, receive: session.receive))
                .fullScreenCover(isPresented: $scanning) {
                    Camera { result in
                        scanning = false
                        switch result {
                        case .success(let scan):
                            session.start { folder, p in session.files += try await Camera.write(scan, folder, p) }
                        case .failure(let e): if !(e is CancellationError) { session.failure = e.localizedDescription }
                        }
                    }.ignoresSafeArea()
                }
                .onChange(of: picked) { _, items in
                    if !items.isEmpty {
                        session.loadPhotos(items)
                        picked = []
                    }
                }
                .navigationDestination(isPresented: $showOutput) {
                    if let preview = session.preview {
                        ResultPreview(
                            product: preview,
                            commit: { name in
                                let record = try await Repository.shared.publish(
                                    preview.files, name: name,
                                    operation: launch.recipe == nil ? tool.rawValue : "workflow", start: sequenceStart)
                                await library.reload()
                                return record
                            }, name: defaultName, sequenceStart: sequenceStart
                        )
                        .toolbar { Button(tr("完成", "Done")) { dismiss() }.accessibilityIdentifier("done") }
                    }
                }
                .sheet(item: $failedStep, onDismiss: resumeWorkflow) { problem in
                    WorkflowRecovery(failure: problem) { changed in
                        retry = (problem, changed)
                        failedStep = nil
                    }
                }
                .sheet(isPresented: $review, onDismiss: presentTableOutput) {
                    NavigationStack {
                        if let product = session.preview {
                            if let book = product.book {
                                PageSorter(book: book) { pages in
                                    review = false
                                    session.start { folder, p in
                                        session.preview = try await Self.extract(pages, folder, p)
                                        showOutput = true
                                    }
                                }
                            } else if !product.tables.isEmpty, let draft = Binding($session.preview) {
                                let busy = session.work != nil || pendingTableOutput != nil
                                GridReview(items: draft.tables, export: exportTables)
                                    .disabled(busy)
                                    .interactiveDismissDisabled(busy)
                                    .safeAreaInset(edge: .bottom) {
                                        if session.work != nil { bottom }
                                    }
                                    .problem($session.failure)
                            }
                        }
                    }
                }
                .problem(review && session.preview?.tables.isEmpty == false ? .constant(nil) : $session.failure)
        }
        .interactiveDismissDisabled(session.work != nil)
        .task {
            guard !didStart else { return }
            didStart = true
            if launch.scan && VNDocumentCameraViewController.isSupported
                && PermissionPurpose.has("NSCameraUsageDescription") { scanning = true }
            if !launch.files.isEmpty { session.load(launch.files) }
            #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("-itb-document-fixture"), tool == .compose {
                    session.start { folder, _ in
                        session.files = try (1...2).map { n in
                            let url = folder.appending(path: "Page \(n).png")
                            let img = Imaging.canvas(CGSize(width: n == 1 ? 720 : 980, height: 920)) { _ in
                                ("iToolbox  /  \(n)\n\n文档扫描 · Invoice\n¥ 128.50" as NSString).draw(
                                    at: CGPoint(x: 55, y: 90),
                                    withAttributes: [
                                        .font: UIFont.systemFont(ofSize: 40), .foregroundColor: UIColor.black,
                                    ])
                            }
                            try img.pngData()!.write(to: url)
                            return url
                        }
                    }
                }
            #endif
        }
    }
    var input: some View {
        Section {
            if tool.acceptsPhotos {
                PhotosPicker(selection: $picked, selectionBehavior: .ordered, matching: .images) {
                    Label(tr("选择照片", "Choose photos"), systemImage: "photo.on.rectangle")
                }
                if VNDocumentCameraViewController.isSupported && PermissionPurpose.has("NSCameraUsageDescription") {
                    Button {
                        scanning = true
                    } label: {
                        Label(tr("扫描文稿", "Scan documents"), systemImage: "doc.viewfinder")
                    }
                }
            }
            Button { route = .files } label: {
                Label(tr("浏览文件", "Browse files"), systemImage: "folder")
            }.accessibilityIdentifier("document-files")
            Button { route = .folder } label: {
                Label(tr("按文件夹筛选", "Filter a folder"), systemImage: "line.3.horizontal.decrease.circle")
            }.accessibilityIdentifier("document-folder")
        }
    }
    @ViewBuilder var options: some View {
        if tool == .compose || (launch.scan && scanPDF) {
            Section(tr("页面", "Page")) {
                Picker(tr("尺寸", "Size"), selection: $step.paper) {
                    ForEach(Paper.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if step.paper != .fit { Toggle(tr("横向", "Landscape"), isOn: $step.horizontal) }
            }
        }
        if tool == .compose || tool == .compress || (launch.scan && scanPDF) {
            Section {
                Picker(tr("目标大小", "Target size"), selection: $step.target) {
                    if tool == .compose || launch.scan { Text(tr("原始画质优先", "High quality")).tag(0) }
                    ForEach([100, 200, 500, 1000, 2000, 5000, 10000], id: \.self) { kb in
                        Text(kb < 1000 ? "\(kb) KB" : "\(kb/1000) MB").tag(kb * 1000)
                    }
                    Text(tr("自定义", "Custom")).tag(-1)
                }.accessibilityIdentifier("target")
                if step.target == -1 {
                    HStack {
                        TextField("KB", text: $custom).keyboardType(.numberPad)
                        Text("KB")
                    }
                }
            } footer: {
                if tool == .compress {
                    Text(tr("优先保留原文字层与矢量。目标按文件计算。", "Preserves text and vectors first. Target per file."))
                }
            }
        }
    }
    @ViewBuilder var bottom: some View {
        if session.work != nil {
            HStack {
                ProgressView(session.progress)
                Button(tr("取消", "Cancel")) {
                    session.work?.cancel()
                    session.progress.cancel()
                }
            }.padding().background(.regularMaterial)
        } else if !session.files.isEmpty {
            Button { run() } label: {
                Text(
                    launch.recipe != nil
                        ? "运行工作流" : (tool == .compose ? tr("生成 PDF", "Create PDF") : tr("处理并预览", "Process and preview"))
                ).frame(maxWidth: .infinity)
            }.prominent().padding().disabled(target < 0 || !(1...999_999).contains(sequenceStart))
                .accessibilityIdentifier("process")
        }
    }
    nonisolated static func extract(_ pages: [PDFLeaf], _ folder: URL, _ progress: Progress) async throws
        -> DocumentProduct
    {
        DocumentProduct(files: try PDFProcessor.export(pages, as: .combined, to: folder, progress: progress))
    }
    private func exportTables(_ tables: [ExtractedTable], _ format: TableOutput) {
        guard review, pendingTableOutput == nil else { return }
        session.start { folder, progress in
            try PDFProcessor.check(progress)
            let output = try await Self.workbook(tables, format, folder)
            try PDFProcessor.check(progress)
            pendingTableOutput = output
            review = false
        }
    }
    private func presentTableOutput() {
        // Keep the draft bound to the grid until the sheet has finished dismissing.
        guard let output = pendingTableOutput else { return }
        pendingTableOutput = nil
        session.preview = output
        showOutput = true
    }
    nonisolated static func workbook(_ tables: [ExtractedTable], _ format: TableOutput, _ folder: URL) async throws
        -> DocumentProduct
    {
        DocumentProduct(files: try await TableReader().export(tables, as: format, into: folder))
    }
    private func resumeWorkflow() {
        guard let retry else { return }
        self.retry = nil
        run(retry: retry)
    }
    private func run(retry: (Recipe.Interruption, DocumentStep)? = nil) {
        var action = step
        if launch.scan { action.tool = scanPDF ? .compose : .filter }
        action.target = target
        let files = session.files
        session.start { folder, progress in
            do {
                if let (failure, replacement) = retry {
                    session.preview = try await failure.resume(replacement, folder: folder, progress: progress)
                } else if let recipe = launch.recipe {
                    session.preview = try await recipe.run(files, folder: folder, progress: progress)
                } else {
                    session.preview = try await action.run(files, in: folder, progress: progress)
                }
            } catch let failure as Recipe.Interruption {
                failedStep = failure
                return
            }
            try Task.checkCancellation()
            if session.preview?.files.isEmpty == true { review = true } else { showOutput = true }
        }
    }
}
extension View {
    func prominent() -> some View {
        toolboxProminent(glass: true).controlSize(.large)
    }
}
struct Camera: UIViewControllerRepresentable {
    let done: (Result<VNDocumentCameraScan, Error>) -> Void
    func makeCoordinator() -> Delegate { Delegate(done) }
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let c = VNDocumentCameraViewController()
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
    final class Delegate: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: (Result<VNDocumentCameraScan, Error>) -> Void
        init(_ done: @escaping (Result<VNDocumentCameraScan, Error>) -> Void) { self.done = done }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            done(.failure(CancellationError()))
        }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            done(.failure(error))
        }
        func documentCameraViewController(
            _ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan
        ) { done(.success(scan)) }
    }
    nonisolated static func write(_ scan: VNDocumentCameraScan, _ folder: URL, _ progress: Progress) async throws
        -> [URL]
    {
        progress.totalUnitCount = Int64(scan.pageCount)
        return try (0..<scan.pageCount).map { i in
            try autoreleasepool {
                try PDFProcessor.check(progress)
                let file = folder.appending(path: "Scan \(i+1).jpg")
                guard let data = scan.imageOfPage(at: i).jpegData(compressionQuality: 0.95) else {
                    throw DocumentIssue.write
                }
                try data.write(to: file, options: .completeFileProtection)
                progress.completedUnitCount += 1
                return file
            }
        }
    }
}
