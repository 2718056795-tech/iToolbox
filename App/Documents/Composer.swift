import ImageIO
import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

/// A preview, a retry and the input list can have different lifetimes.
/// Only the last owner of a successful job removes its private directory.
@MainActor final class DocumentJob {
    nonisolated let folder: URL
    private var adopted = false
    init(_ folder: URL) { self.folder = folder }
    func adopt() { adopted = true }

    nonisolated func contains(_ file: URL) -> Bool {
        file.standardizedFileURL.pathComponents.starts(with: folder.standardizedFileURL.pathComponents)
    }
    deinit {
        guard adopted else { return }
        // A job may contain hundreds of converted pages. Retire it with one
        // rename, then remove its contents away from the main actor.
        let retired = folder.deletingLastPathComponent().appending(path: "Retired-" + UUID().uuidString)
        let path: URL
        do {
            try FileManager.default.moveItem(at: folder, to: retired)
            path = retired
        } catch {
            path = folder
        }
        Task.detached(priority: .utility) { DocumentDisk.clean(path) }
    }
}

enum DocumentJobScope {
    // Products created by async engines keep their job even when presented
    // independently of session.preview (for example a table export).
    // Child tasks can inherit a task-local long after a conversion returns.
    // Only the writer and the products it returns should own a directory.
    final class Scope: @unchecked Sendable {
        weak var job: DocumentJob?
        init(_ job: DocumentJob) { self.job = job }
    }
    @TaskLocal static var scope: Scope?
    static var current: DocumentJob? { scope?.job }
}

@MainActor @Observable final class DocumentSession {
    var files: [URL] = [] {
        didSet { inputJobs.removeAll { !files.contains(where: $0.contains) } }
    }
    var preview: DocumentProduct?
    var failure: String?
    var progress = Progress(totalUnitCount: 1)
    var work: Task<Void, Never>?
    var saving = false
    var busy: Bool { work != nil || saving }
    private var inputJobs = [DocumentJob]()
    private var unsavedCaptures = Set<URL>()
    private(set) var previewCaptures = Set<URL>()
    var pendingCaptures: Set<URL> { unsavedCaptures.intersection(files) }

    func addCaptures(_ operation: @escaping @MainActor (URL, Progress) async throws -> [URL]) {
        start(operation, commit: { urls in
            self.unsavedCaptures.formUnion(urls)
            self.files += urls
        })
    }

    func publish(_ files: [URL], captures: Set<URL>, name: String?, operation: String,
                 start: Int = 1, repository: Repository = .shared) async throws -> DocumentRecord {
        let held = inputJobs + (preview?.jobs ?? [])
        defer { withExtendedLifetime(held) {} }
        let saved = preview?.files == files ? previewCaptures.intersection(captures) : []
        let record = try await repository.publish(files, name: name, operation: operation, start: start)
        unsavedCaptures.subtract(saved)
        return record
    }

    // Page selection replaces a workflow draft with final files.
    func finishReview(_ product: DocumentProduct) {
        var result = product
        result.retainInputs(from: inputJobs + (preview?.jobs ?? []))
        if preview?.missed == true { result.earlierMiss = true }
        preview = result
    }
    func extracted(_ product: DocumentProduct, captures: Set<URL>) {
        finishReview(product)
        previewCaptures.formIntersection(captures)
    }

    /// Only adopt a job after returning to the main actor. Cancelling during
    /// the last write must not append inputs or present an unfinished preview.
    func start<Value>(_ operation: @escaping @MainActor (URL, Progress) async throws -> Value,
                      commit: @escaping @MainActor (Value) -> Void,
                      onCancel: @escaping @MainActor () -> Void = {}) {
        guard !busy else { return }
        progress = Progress(totalUnitCount: 1)
        failure = nil
        let held = inputJobs + (preview?.jobs ?? [])
        work = Task {
            defer {
                withExtendedLifetime(held) {}
                work = nil
            }
            var pending: URL?
            do {
                try PDFProcessor.check(progress)
                let folder = try DocumentDisk.job()
                pending = folder
                let job = DocumentJob(folder)
                let value = try await DocumentJobScope.$scope.withValue(.init(job)) {
                    try await operation(folder, progress)
                }
                try PDFProcessor.check(progress)
                job.adopt()
                commit(value)
                if files.contains(where: job.contains) { inputJobs.append(job) }
            } catch {
                // Earlier jobs can contain the inputs of a retry or an open
                // review. Remove only this attempt, after its writers stopped.
                if let pending {
                    await Task.detached(priority: .utility) { DocumentDisk.clean(pending) }.value
                }
                if error is CancellationError || Task.isCancelled || progress.isCancelled {
                    onCancel()
                } else {
                    failure = error.localizedDescription
                }
            }
        }
    }
    func addInputs(_ operation: @escaping @MainActor (URL, Progress) async throws -> [URL]) {
        start(operation, commit: { self.files += $0 })
    }
    func process(_ operation: @escaping @MainActor (URL, Progress) async throws -> DocumentProduct,
                 ready: @escaping @MainActor (DocumentProduct) -> Void,
                 interrupted: @escaping @MainActor (Recipe.Interruption) -> Void,
                 onCancel: @escaping @MainActor () -> Void = {}) {
        // Bind the camera inputs to this preview, not to the list at save time.
        let captures = pendingCaptures
        let dependencies = inputJobs + (preview?.jobs ?? [])
        start { folder, progress -> Result<DocumentProduct, Recipe.Interruption> in
            do {
                return .success(try await operation(folder, progress))
            } catch let failure as Recipe.Interruption {
                // A checkpoint is a usable result. Retain its completed stages
                // so the recovery sheet can resume without re-importing.
                return .failure(failure)
            }
        } commit: { result in
            // Retrying an earlier checkpoint can fail again before producing
            // new files. Keep the caller's captured checkpoint alive until the
            // next owner has claimed all files, including that first stage.
            defer { withExtendedLifetime(operation) {} }
            switch result {
            case .failure(var failure):
                failure.retainInputs(from: dependencies)
                interrupted(failure)
            case .success(var output):
                output.retainInputs(from: dependencies)
                self.preview = output
                self.previewCaptures = captures.intersection(output.representedSources)
                ready(output)
            }
        } onCancel: { onCancel() }
    }
    func load(_ launch: DocumentLaunch) {
        load(launch.files, pdfStem: launch.pdfStem, retaining: launch.sourceFolder)
    }
    func load(_ urls: [URL], pdfStem: String? = nil, retaining source: MediaFolder? = nil) {
        addInputs { folder, _ in
            defer { withExtendedLifetime(source) {} }
            let names = Set(self.files.map { $0.lastPathComponent.lowercased() })
            return try await Self.copy(urls, folder, pdfStem: pdfStem, excluding: names)
        }
    }
    nonisolated static func copy(_ urls: [URL], _ folder: URL, pdfStem: String? = nil,
                                excluding names: Set<String> = []) async throws -> [URL] {
        guard pdfStem == nil || urls.count == 1 else { throw DocumentIssue.invalid }
        var reserved = names
        return try urls.map { url in
            try Task.checkCancellation()
            let file = try DocumentDisk.imported(url, into: folder, pdfStem: pdfStem, excluding: reserved)
            reserved.insert(file.lastPathComponent.lowercased())
            return file
        }
    }
    func receive(_ items: [ImportItem]) {
        addInputs { folder, progress in
            // Each picker request has a different job directory. ZIP entries
            // share one namespace across all selections in this session.
            let names = Set(self.files.map { $0.lastPathComponent.lowercased() })
            return try await Self.stage(items, in: folder, progress: progress, excluding: names)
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
                let dst = try DocumentDisk.importDestination(copy.name, into: folder, excluding: reserved,
                                                             copiedExtension: copy.url.pathExtension)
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
    func cancel() {
        work?.cancel()
        progress.cancel()
    }
    func finish() {
        cancel()
        preview = nil
        files = []
        previewCaptures.removeAll()
        unsavedCaptures.removeAll()
    }
    func loadPhotos(_ items: [PhotosPickerItem]) {
        addInputs { folder, progress in
            let names = Set(self.files.map { $0.lastPathComponent.lowercased() })
            return try await Self.photos(items, folder, progress, excluding: names)
        }
    }
    nonisolated static func photos(_ items: [PhotosPickerItem], _ folder: URL, _ progress: Progress,
                                   excluding names: Set<String>) async throws
        -> [URL]
    {
        var result = [URL]()
        progress.totalUnitCount = Int64(items.count)
        for (index, item) in items.enumerated() {
            try PDFProcessor.check(progress)
            let loaded = try await item.loadTransferable(type: Data.self)
            try PDFProcessor.check(progress)
            guard let data = loaded,
                let src = CGImageSourceCreateWithData(data as CFData, nil),
                let uti = CGImageSourceGetType(src), let ext = UTType(uti as String)?.preferredFilenameExtension
            else { throw DocumentIssue.invalid }
            let url = try DocumentDisk.available(folder, "Photo \(index+1)", ext, excluding: names)
            try data.write(to: url, options: .completeFileProtection)
            result.append(url)
            progress.completedUnitCount += 1
        }
        return result
    }
}
extension SignatureConsent.Batch {
    @MainActor init?(session: DocumentSession, launch: DocumentLaunch, step: DocumentStep) {
        guard step.tool == .sign, launch.recipe == nil, !launch.scan,
              !session.busy, session.files.count > 1, let ink = step.ink else { return nil }
        self.init(session: ObjectIdentifier(session), launch: launch.id, step: step.id,
                  files: session.files, page: step.page, ink: ink,
                  x: step.mark.x, y: step.mark.y, scale: step.mark.scale)
    }

    // Only stat the staged inputs at the two taps, never during view rendering.
    var versions: [LibraryStorage.Version] {
        files.compactMap { try? LibraryStorage.version(at: $0) }
    }
}

struct Composer: View {
    let launch: DocumentLaunch
    private let onPublished: (@MainActor (DocumentRecord) async -> Void)?
    @State var session = DocumentSession()
    @State var step: DocumentStep
    @State private var signatureConsent = SignatureConsent()
    @State private var confirmingSignature = false
    @State private var scanPDF = true
    @State private var confirmDiscard = false
    @State private var discardCloses = true
    @State private var route: ImportRoute?
    @State var scanning = false
    @State private var scanningCode = false
    @State private var liveCode: BarcodeReport.Code?
    @State private var archiveSelection: [URL]?
    @State private var acceptsPassword = false
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var didStart = false
    @State var picked = [PhotosPickerItem]()
    @State var custom = "1500"
    @State var showOutput = false
    @State var review = false
    @State private var failedStep: Recipe.Interruption?
    @State private var retry: (Recipe.Interruption, DocumentStep)?
    @Environment(DocumentLibrary.self) var library
    @Environment(\.dismiss) var dismiss
    init(launch: DocumentLaunch, onPublished: (@MainActor (DocumentRecord) async -> Void)? = nil) {
        self.launch = launch
        self.onPublished = onPublished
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
        let tool = launch.tool
        if [.unzip, .store, .compress, .word, .slides, .jpg, .long, .extractText, .oddEven].contains(tool) { return "" }
        return tool == .rename ? "iToolbox" : tool.name
    }
    var target: Int {
        if launch.scan && !scanPDF { return 0 }
        if step.target >= 0 { return step.target }
        guard let n = Int(custom), (1...1_000_000).contains(n) else { return -1 }
        return n * 1000
    }
    private func close() {
        guard !session.busy else { return }
        if session.pendingCaptures.isEmpty { dismiss() }
        else {
            discardCloses = true
            confirmDiscard = true
        }
    }

    private func returnToSelection() {
        guard !session.busy else { return }
        if session.pendingCaptures.isEmpty {
            session.files = []
            session.preview = nil
            session.failure = nil
        } else {
            discardCloses = false
            confirmDiscard = true
        }
    }

    private var discardMessage: String {
        if launch.scan && launch.recipe == nil {
            return tr("关闭后将丢失未保存的扫描页。可返回选择 PNG 和「原色」，关闭自动校正后导出图片。",
                      "Unsaved scans will be lost. Go back, choose PNG and Original, and turn off perspective correction to export images.")
        }
        return tr("关闭后将丢失未保存的扫描页。可返回处理并保存副本。",
                  "Unsaved scans will be lost. Go back to process and save a copy.")
    }

    private var checkingArchive: Bool {
        tool == .unzip && launch.recipe == nil && !session.files.isEmpty && archiveSelection != session.files
    }

    private func finishLiveScan() {
        guard let code = liveCode else { return }
        liveCode = nil
        // Wait for dismissal before pushing the normal copy/export preview.
        session.process { folder, progress in
            try await BarcodeReader.cameraResult(code, in: folder, progress: progress)
        } ready: { _ in
            showOutput = true
        } interrupted: { failure in
            session.failure = failure.localizedDescription
        }
    }

    private func beginScan() {
        let previous = session.files
        guard !previous.isEmpty else { scanning = true; return }
        let inputTool = tool
        session.start { _, progress in
            try await Camera.checkCapacity(previous, tool: inputTool, progress: progress)
        } commit: { _ in scanning = true }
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
                    ExtraOptions(step: $step, files: session.files, session: session)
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
            }.disabled(session.busy)
                .scrollContentBackground(.hidden).background(ToolboxBackdrop())
                .navigationTitle(launch.scan ? "扫描文稿" : (launch.recipe?.name ?? tool.name)).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if session.files.isEmpty {
                            Button(tr("关闭", "Close")) { close() }.disabled(session.busy)
                        } else {
                            Button { returnToSelection() } label: {
                                Image(systemName: "chevron.backward").font(.body.weight(.semibold))
                            }
                            .disabled(session.busy)
                            .accessibilityLabel("返回选择文件")
                            .accessibilityIdentifier("workspace-back")
                        }
                    }
                    if !session.files.isEmpty {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(role: .destructive) { returnToSelection() } label: {
                                Image(systemName: "trash")
                            }
                            .tint(.red)
                            .disabled(session.busy)
                            .accessibilityLabel("清除已选文件")
                            .accessibilityIdentifier("composer-trash")
                        }
                    }
                }
                .safeAreaInset(edge: .bottom) { bottom }
                .modifier(DocumentImport(route: $route, format: tool.importFormat, multiple: true,
                                         issue: $session.failure, receive: session.receive))
                .task(id: session.files) {
                    guard tool == .unzip, launch.recipe == nil else { return }
                    let files = session.files
                    guard archiveSelection != files else { return }
                    step.text = ""
                    acceptsPassword = false
                    let show = await UniversalArchive.shouldShowPassword(for: files)
                    guard !Task.isCancelled, session.files == files else { return }
                    acceptsPassword = show
                    archiveSelection = files
                }
                .fullScreenCover(isPresented: $scanningCode, onDismiss: finishLiveScan) {
                    LiveBarcodeCamera { code in liveCode = code }
                }
                .fullScreenCover(isPresented: $scanning) {
                    Camera { result in
                        scanning = false
                        switch result {
                        case .success(let scan):
                            let previous = session.files
                            let inputTool = tool
                            session.addCaptures { folder, p in
                                try await Camera.write(scan, folder, p, previous: previous, tool: inputTool)
                            }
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
                        let captures = session.previewCaptures
                        ResultPreview(
                            product: preview,
                            commit: { name in
                                let record = try await session.publish(
                                    preview.files, captures: captures, name: name,
                                    operation: launch.recipe == nil ? tool.rawValue : "workflow", start: sequenceStart)
                                await onPublished?(record)
                                await library.reload()
                                return record
                            }, name: defaultName, sequenceStart: sequenceStart, saving: $session.saving
                        )
                        .toolbar {
                            Button(tr("完成", "Done")) { close() }
                                .disabled(session.busy).accessibilityIdentifier("done")
                        }
                    }
                }
                .sheet(item: $failedStep, onDismiss: resumeWorkflow) { problem in
                    WorkflowRecovery(failure: problem) { changed in
                        retry = (problem, changed)
                        failedStep = nil
                    }
                }
                .sheet(isPresented: $review) {
                    NavigationStack {
                        if let product = session.preview {
                            if let book = product.book {
                                PageSorter(book: book) { pages in
                                    review = false
                                    let inputs = session.files
                                    let captures = session.previewCaptures
                                    let steps = launch.recipe?.steps.map(\.tool) ?? []
                                    session.start { folder, p in
                                        try await Self.extract(pages, folder, p, from: book, inputs: inputs,
                                                               captures: captures, steps: steps,
                                                               sources: product.pageSources)
                                    } commit: { result in
                                        session.extracted(result.0, captures: result.1)
                                        showOutput = true
                                    }
                                }
                            } else if !product.tables.isEmpty, let draft = Binding($session.preview) {
                                WorkflowTableReview(session: session, tables: draft.tables, name: defaultName,
                                                    operation: launch.recipe == nil ? tool.rawValue : "workflow",
                                                    onPublished: onPublished)
                            }
                        }
                    }.interactiveDismissDisabled(session.busy || session.preview?.tables.isEmpty == false)
                }
                .problem(review && session.preview?.tables.isEmpty == false ? .constant(nil) : $session.failure)
        }
        .tint(Color.toolboxTint)
        .interactiveDismissDisabled(session.busy || !session.pendingCaptures.isEmpty)
        .alert(tr("放弃未保存的扫描页？", "Discard unsaved scans?"),
               isPresented: $confirmDiscard) {
            Button(discardCloses ? tr("放弃并关闭", "Discard and close") : "放弃并返回选择", role: .destructive) {
                if discardCloses { dismiss() }
                else {
                    session.files = []
                    session.preview = nil
                    session.failure = nil
                }
            }
            Button(tr("返回", "Go back"), role: .cancel) {}
        } message: {
            Text(discardMessage)
        }
        .task {
            guard !didStart else { return }
            didStart = true
            if launch.scan && launch.files.isEmpty && VNDocumentCameraViewController.isSupported
                && PermissionPurpose.has("NSCameraUsageDescription") { scanning = true }
            if !launch.files.isEmpty { session.load(launch) }
            #if DEBUG && targetEnvironment(simulator)
                if ProcessInfo.processInfo.arguments.contains("-itb-table-review-fixture"), tool == .table {
                    session.addInputs { folder, _ in [try TableSample.make(in: folder)] }
                }
                if ProcessInfo.processInfo.arguments.contains("-itb-document-fixture"), tool == .compose {
                    session.addInputs { folder, _ in
                        try (1...2).map { n in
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
            if tool == .barcodes && launch.recipe == nil {
                Button { scanningCode = true } label: {
                    Label(tr("相机扫码", "Scan with camera"), systemImage: "qrcode.viewfinder")
                }
                .accessibilityIdentifier("barcode-camera")
            }
            if tool.acceptsPhotos {
                PhotosPicker(selection: $picked, selectionBehavior: .ordered, matching: .images) {
                    Label(tr("选择照片", "Choose photos"), systemImage: "photo.on.rectangle")
                }
                if VNDocumentCameraViewController.isSupported && PermissionPurpose.has("NSCameraUsageDescription") {
                    Button {
                        beginScan()
                    } label: {
                        Label(tr("扫描文稿", "Scan documents"), systemImage: "doc.viewfinder")
                    }
                }
            }
            if tool.importFormat == .pdf && textSize < .xxLarge {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        pdfBrowse.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        Divider().frame(height: 24)
                        pdfFilter.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        pdfBrowse
                        pdfFilter
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.toolboxTint)
            } else {
                Button { route = .files } label: {
                    Label(tool.importFormat == .pdf ? tr("选择 PDF", "Choose PDF") : tr("浏览文件", "Browse files"),
                          systemImage: "folder")
                }.accessibilityIdentifier("document-files")
                Button { route = .folder } label: {
                    Label(tr("按文件夹筛选", "Filter a folder"), systemImage: "line.3.horizontal.decrease.circle")
                }.accessibilityIdentifier("document-folder")
            }
        }
    }

    // Two Labels in one List row can adopt iOS's icon-only style. Keep the
    // localized titles as explicit text with independent 44-point tap areas.
    private var pdfBrowse: some View {
        Button { route = .files } label: {
            HStack(spacing: 7) {
                Image(systemName: "folder").accessibilityHidden(true)
                Text(tr("选择 PDF", "Choose PDF"))
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("document-files")
    }

    private var pdfFilter: some View {
        Button { route = .folder } label: {
            HStack(spacing: 7) {
                Image(systemName: "line.3.horizontal.decrease.circle").accessibilityHidden(true)
                Text(tr("按文件夹筛选", "Filter a folder"))
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }.accessibilityIdentifier("document-folder")
    }

    @ViewBuilder var options: some View {
        if tool == .compose || (launch.scan && scanPDF) {
            Section(tr("页面", "Page")) {
                Picker(tr("尺寸", "Size"), selection: $step.paper) {
                    ForEach(Paper.allCases, id: \.self) { Text($0.label).tag($0) }
                }.accessibilityValue(step.paper.label).accessibilityIdentifier("compose-paper")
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
        if tool == .unzip && launch.recipe == nil {
            if checkingArchive {
                ProgressView(tr("正在检查压缩包", "Checking archives"))
            } else if acceptsPassword && !session.files.isEmpty {
                Section {
                    SecureField(tr("解压密码（未加密请留空）", "Password (optional)"), text: $step.text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .privacySensitive()
                        .accessibilityIdentifier("archive-password")
                } header: {
                    Text(tr("解压设置", "Extraction Options"))
                } footer: {
                    Text(tr("密码仅用于 RAR。暂不支持分卷 RAR 或加密的 7Z、ZIP。",
                            "Passwords apply to RAR only. Split RAR and encrypted 7Z or ZIP are unsupported."))
                }
            } else {
                Text(session.files.isEmpty
                     ? tr("支持 ZIP、7Z、RAR、TAR、GZ、BZ2、XZ、LZMA、LZ4 等格式。选择 RAR 后可输入密码。",
                          "Supports ZIP, 7Z, RAR, TAR, GZ, BZ2, XZ, LZMA and LZ4. Select RAR to enter a password.")
                     : tr("将保留原目录结构。暂不支持加密的 7Z 或 ZIP。",
                          "Folder structure is preserved. Encrypted 7Z and ZIP are unsupported."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
    private var missingSignature: Bool { tool == .sign && launch.recipe == nil && step.ink == nil }

    private var signatureBatch: SignatureConsent.Batch? {
        SignatureConsent.Batch(session: session, launch: launch, step: step)
    }

    private func cancelSignature() {
        guard confirmingSignature || signatureConsent.pending != nil else { return }
        confirmingSignature = false
        signatureConsent.cancel()
    }

    @ViewBuilder var bottom: some View {
        if session.work != nil {
            HStack(spacing: 12) {
                ProgressView(session.progress)
                Button(tr("取消", "Cancel")) { session.cancel() }
                    .frame(minWidth: 44, minHeight: 44)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial)
        } else if !session.files.isEmpty {
            Button { run() } label: {
                Text(
                    launch.recipe != nil
                        ? "运行工作流" : (tool == .compose ? tr("生成 PDF", "Create PDF") : tr("处理并预览", "Process and preview"))
                )
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
            }.prominent().padding().disabled(checkingArchive || missingSignature || target < 0 || !(1...999_999).contains(sequenceStart))
                .accessibilityIdentifier("process")
                .alert(tr("批量签署 PDF？", "Sign multiple PDFs?"),
                       isPresented: $confirmingSignature, presenting: signatureConsent.pending) { request in
                    Button(tr("签署并预览", "Sign and preview")) { run(confirmedSignature: request) }
                    Button(tr("取消", "Cancel"), role: .cancel) { cancelSignature() }
                } message: { request in
                    Text(tr("将把同一笔迹添加到 \(request.count) 份 PDF 各自的第 \(request.page) 页。仅添加签名图像，不含数字证书。",
                            "Add the same signature to page \(request.page) of each of the \(request.count) PDFs. This adds an image only, without a digital certificate."))
                }
                .onChange(of: signatureBatch) { cancelSignature() }
                .onDisappear { cancelSignature() }
        }
    }
    nonisolated static func extract(_ pages: [PDFLeaf], _ folder: URL, _ progress: Progress,
                                    from book: PDFBook, inputs: [URL], captures: Set<URL>, steps: [DocumentTool],
                                    sources: PageSources? = nil)
        async throws -> (DocumentProduct, Set<URL>) {
        let output = try PDFProcessor.export(pages, as: .combined, to: folder, progress: progress)
        var product = DocumentProduct(files: output)
        if let sources, let file = output.first {
            product.pageSources.pages[file] = pages.map { sources.page($0.file, $0.index) }
            return (product, captures.intersection(product.representedSources))
        }
        // Callers without a workflow map can only infer positions when all
        // intermediate steps preserve order and every source page is known.
        let ordered: Set<DocumentTool> = [.compose, .filter, .compress, .watermark, .redact,
                                          .crop, .searchable, .runningTitle, .uniformPaper, .monochrome, .pages]
        guard !captures.isEmpty, steps.allSatisfy(ordered.contains),
              let sources = try? ImageFileSource.documentPages(inputs, limit: PDFBook.limit),
              sources.count == book.pages.count else { return (product, []) }
        let selected = Set(pages.map(\.id))
        let saved = book.pages.indices.filter { selected.contains(book.pages[$0].id) }.map { sources[$0].file }
        return (product, captures.intersection(saved))
    }
    nonisolated static func workbook(_ tables: [ExtractedTable], _ format: TableOutput, _ folder: URL,
                                     calculateFormattedNumbers: Bool = false) async throws
        -> DocumentProduct
    {
        DocumentProduct(files: try await TableReader().export(tables, as: format, into: folder,
                                                               calculateFormattedNumbers: calculateFormattedNumbers))
    }
    private func resumeWorkflow() {
        guard let retry else { return }
        self.retry = nil
        run(retry: retry)
    }

    // Word already writes one file per named input. The image and text engines
    // use generic names in private subdirectories. Name those results before
    // preview so "Keep names", Quick Look and the saved files all agree.
    nonisolated static func convert(_ step: DocumentStep, files: [URL], in folder: URL,
                                    progress: Progress) async throws -> DocumentProduct {
        var output = try await step.run(files, in: folder, progress: progress)
        guard [.jpg, .long, .extractText].contains(step.tool) else { return output }

        var named = [URL]()
        var reserved = Set<String>()
        for (index, source) in files.enumerated() {
            try PDFProcessor.check(progress)
            let count: Int
            if step.tool == .long && step.splitLong == true {
                guard output.longImageCounts.count == files.count else { throw DocumentIssue.write }
                count = output.longImageCounts[index]
            } else if step.tool != .jpg || files.count == output.files.count {
                count = 1
            } else if files.count == 1 {
                count = output.files.count
            } else {
                // Do not infer the source of a page from a localized filename.
                count = try autoreleasepool { try PDFProcessor.openForCopying(source).pageCount }
            }
            guard count > 0, count <= output.files.count - named.count else { throw DocumentIssue.write }
            let pages = Array(output.files[named.count..<(named.count + count)])
            let results = try DocumentDisk.namePDFExports(pages, stem: source.stem, in: folder,
                                                          progress: progress, excluding: reserved)
            reserved.formUnion(results.map { $0.lastPathComponent.lowercased() })
            named.append(contentsOf: results)
        }
        guard named.count == output.files.count else { throw DocumentIssue.write }
        let sources = output.pageSources
        output.pageSources = PageSources()
        for (previous, file) in zip(output.files, named) {
            output.pageSources.pages[file] = sources.pages[previous]
        }
        output.files = named
        return output
    }

    private func run(retry: (Recipe.Interruption, DocumentStep)? = nil,
                     confirmedSignature request: SignatureConsent.Request? = nil) {
        // A stale alert must never fall through to the single-file path.
        if let request {
            guard signatureConsent.pending?.id == request.id else { return }
            let current = signatureBatch
            guard signatureConsent.confirm(request, current: current, versions: current?.versions ?? []) else {
                session.failure = tr("签署内容已变更或无法核对。请检查后重新确认。",
                                     "The signing details changed or could not be verified. Check them and confirm again.")
                return
            }
        } else if let batch = signatureBatch {
            guard !confirmingSignature else { return }
            confirmingSignature = signatureConsent.request(batch, versions: batch.versions)
            if !confirmingSignature {
                session.failure = tr("无法核对本次签署的文件和笔迹。请重新选择。",
                                     "Couldn’t verify the files and signature. Select them again.")
            }
            return
        }
        guard !session.busy, !checkingArchive, !missingSignature else { return }
        var action = step
        if launch.scan { action.tool = scanPDF ? .compose : .filter }
        action.target = target
        let files = session.files
        session.process { folder, progress in
            if let (failure, replacement) = retry {
                return try await failure.resume(replacement, folder: folder, progress: progress)
            }
            if let recipe = launch.recipe {
                return try await recipe.run(files, folder: folder, progress: progress)
            }
            return try await Self.convert(action, files: files, in: folder, progress: progress)
        } ready: { output in
            if output.files.isEmpty { review = true } else { showOutput = true }
        } interrupted: { failure in
            failedStep = failure
        } onCancel: {
            if let (previous, edited) = retry { failedStep = previous.afterCancelledRetry(edited) }
        }
    }
}
extension View {
    func prominent() -> some View {
        toolboxProminent(glass: true).buttonBorderShape(.capsule).controlSize(.large)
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
    nonisolated static func checkCapacity(_ previous: [URL], tool: DocumentTool, progress: Progress) async throws {
        try CameraPages.validate(count: 1, previous: previous, tool: tool, progress: progress)
    }

    nonisolated static func write(_ scan: VNDocumentCameraScan, _ folder: URL, _ progress: Progress,
                                  previous: [URL], tool: DocumentTool) async throws -> [URL] {
        try CameraPages.write(count: scan.pageCount, in: folder, previous: previous, tool: tool, progress: progress) {
            scan.imageOfPage(at: $0)
        }
    }
}

/// Keep VisionKit in charge of capture. Read, verify and release a single
/// page at a time. A failed final page must not publish the first ones.
enum CameraPages {
    // Check before presenting VisionKit and again with its actual page count.
    // File-only tools can include arbitrary documents and do not expand them.
    static func validate(count: Int, previous: [URL], tool: DocumentTool, progress: Progress) throws {
        try PDFProcessor.check(progress)
        guard count > 0 else { throw DocumentIssue.invalid }
        let limit: Int
        switch tool {
        case .cards: limit = 2
        case .table: limit = TableReader.limit
        case .barcodes: limit = BarcodeReport.maxSheets
        default: limit = PDFBook.limit
        }
        let overflow = DocumentIssue("加入本次扫描后将超过 \(limit) 页上限，请减少输入或分批扫描。",
                                     "Adding this scan exceeds the \(limit)-page limit. Remove inputs or scan in batches.")
        guard count <= limit, previous.count <= limit - count else { throw overflow }
        if tool.importFormat == .localFiles { return }
        var remaining = limit - count
        for file in previous {
            try PDFProcessor.check(progress)
            let pages = try autoreleasepool { () throws -> Int in
                if file.isPDF && tool.importFormat == .tableSources {
                    return try PDFProcessor.openForCopying(file).pageCount
                }
                return try ImageFileSource.documentPages([file], limit: limit).count
            }
            guard pages <= remaining else { throw overflow }
            remaining -= pages
        }
        try PDFProcessor.check(progress)
    }

    static func write(count: Int, in folder: URL, previous: [URL], tool: DocumentTool = .filter, progress: Progress,
                      image: (Int) throws -> UIImage) throws -> [URL] {
        try validate(count: count, previous: previous, tool: tool, progress: progress)
        let reserved = Set(previous.map { $0.lastPathComponent.lowercased() })
        progress.totalUnitCount = Int64(count)
        return try PhotoEngine.stagedOutputs(in: folder, progress: progress, excluding: reserved) { stage in
            try (0..<count).map { i in
                try autoreleasepool {
                    try PDFProcessor.check(progress)
                    let file = stage.appending(path: "Scan \(i+1).jpg")
                    guard let data = try image(i).jpegData(compressionQuality: 0.95) else {
                        throw DocumentIssue.write
                    }
                    try PDFProcessor.check(progress)
                    try data.write(to: file, options: [.withoutOverwriting, .completeFileProtection])
                    guard try file.bytes() == data.count else { throw DocumentIssue.write }
                    try DocumentDisk.verify(file)
                    progress.completedUnitCount += 1
                    return file
                }
            }
        }
    }
}
