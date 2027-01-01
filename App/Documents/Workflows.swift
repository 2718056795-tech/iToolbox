import SwiftUI
import UniformTypeIdentifiers

extension DocumentTool {
    static let stepGroups: [(title: String, tools: [DocumentTool])] = [
        ("PDF 格式转换", [.compose, .png, .jpg, .long, .word, .slides, .extractText, .searchable]),
        ("页面与压缩", [.merge, .split, .pages, .crop, .compress]),
        ("排版与打印", DocumentTool.pageLayoutTools),
        ("文字与表格", [.ocr, .table, .barcodes]),
        ("扫描与证件", [.filter, .cards]),
        ("水印与签名", [.watermark, .redact, .ink]),
        ("文件管理", [.rename, .zip, .unzip])
    ]

    var output: UTType? {
        switch self {
        case .compose, .compress, .merge, .split, .searchable, .pages, .crop, .watermark, .sign, .redact,
             .insertBlank, .runningTitle, .nUp, .uniformPaper, .monochrome, .oddEven: return .pdf
        case .png, .long, .ink, .filter: return .png
        case .jpg: return .jpeg
        case .ocr, .extractText, .barcodes: return .plainText
        case .zip: return .zip
        case .word: return UTType(filenameExtension: "docx") ?? .data
        case .slides: return UTType(filenameExtension: "pptx") ?? .data
        case .table: return .spreadsheet
        case .cards, .unzip, .store, .rename: return nil
        }
    }
    var terminal: Bool { [.pages, .table, .rename, .store, .cards].contains(self) }

    func acceptsOutput(of previous: DocumentTool) -> Bool {
        guard !previous.terminal else { return false }
        // An extraction can yield arbitrary files. Office documents also
        // use ZIP containers, but are not accepted archive input filenames.
        if importFormat == .localFiles { return true }
        if importFormat == .zipArchive { return previous == .zip }
        guard let output = previous.output else { return false }
        return types.contains { output.conforms(to: $0) }
    }
}

extension DocumentStep {
    var requiresSeparateSignature: Bool { tool == .sign || ink != nil }

    /// Only check parameters that are independent of the selected input.
    /// Page counts and the actual fit of each title are checked by the engine.
    var recipeIssue: String? {
        // Legacy steps must neither replay saved ink nor fall back to a
        // text watermark when the signature is absent. Extraction is separate.
        if requiresSeparateSignature {
            return tr("请移除此步骤，完成后在「PDF 工具」中单独确认签名。",
                      "Remove this step and confirm your signature separately in PDF Tools after processing.")
        }
        switch tool {
        case .compress:
            if target <= 0 { return tr("请设置压缩大小。", "Choose a positive target size.") }
        case .watermark:
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return tr("请填写水印。", "Enter watermark text.")
            }
        case .rename:
            if (try? DocumentDisk.safe(text)) == nil { return tr("请填写有效的文件名前缀。", "Enter a valid filename prefix.") }
            if !(1...999_999).contains(sequenceStart) {
                return tr("请设置 1 至 999999 之间的起始序号。", "Choose a start number between 1 and 999999.")
            }
        case .runningTitle:
            do { _ = try PrintLayout.titles(layout) }
            catch let problem as PrintLayout.Issue { return problem.message }
            catch { return error.localizedDescription }
        case .redact:
            let phrases: [String]
            do { phrases = try RedactionPlan.phrases(text) }
            catch { return error.localizedDescription }
            if !redactManual && phrases.isEmpty {
                return tr("请输入要涂黑的文字，或选用手动框选。", "Enter text to redact or select a manual area.")
            }
            if redactManual {
                guard (1...PDFBook.limit).contains(page),
                      PDFRedaction.manualBox(x: redactX, y: redactY, width: redactW, height: redactH,
                                             page: CGSize(width: 100, height: 100)) != nil else {
                    return tr("请检查页码，框选区域须在页内且宽高至少各占 2%。",
                              "Check the page number and keep the box on the page, at least 2% wide and tall.")
                }
            }
        default: break
        }
        return nil
    }
}

struct Recipe: Identifiable, Codable {
    var id = UUID()
    var name: String
    var steps: [DocumentStep]
    static let examples = [
        Recipe(
            name: "照片报名材料",
            steps: [
                .init(tool: .compose), .init(tool: .compress, target: 2_000_000), .init(tool: .rename, text: "报名材料"),
            ]),
        Recipe(name: "合并与水印", steps: [.init(tool: .merge), .init(tool: .watermark, text: "仅供审阅")]),
        Recipe(
            name: "可搜索扫描件",
            steps: [.init(tool: .filter, style: .enhance), .init(tool: .compose), .init(tool: .searchable)]),
        Recipe(name: "表格核对与导出", steps: [.init(tool: .table)]),
        Recipe(name: "证件正反面", steps: [.init(tool: .cards, text: "仅供本次办理使用")]),
        Recipe(name: "图片识字转 Word", steps: [.init(tool: .compose, paper: .fit), .init(tool: .word, wordMode: .ocr)]),
    ]
    var stepProblem: (id: UUID, message: String)? {
        var seen = Set<UUID>()
        for (i, step) in steps.enumerated() {
            guard seen.insert(step.id).inserted else {
                return (step.id, tr("步骤标识重复，请重新添加该步骤。", "Duplicate step ID. Remove and add the step again."))
            }
            if i > 0 {
                let prior = steps[i - 1].tool
                if prior.terminal {
                    return (steps[i - 1].id, tr("第 \(i) 步「\(prior.name)」只能放在最后。",
                                                "Step \(i) (\(prior.name)) must come last."))
                }
                if !step.tool.acceptsOutput(of: prior) {
                    return (step.id, tr("第 \(i + 1) 步「\(step.tool.name)」无法接收「\(prior.name)」的结果。",
                                        "Step \(i + 1) (\(step.tool.name)) cannot use the output of \(prior.name)."))
                }
            }
            if let issue = step.recipeIssue {
                return (step.id, tr("第 \(i + 1) 步「\(step.tool.name)」", "Step \(i + 1) (\(step.tool.name)) ") + issue)
            }
        }
        return nil
    }
    var setupIssue: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return tr("请填写工作流名称。", "Enter a workflow name.")
        }
        if steps.isEmpty { return tr("请添加步骤。", "Add a step.") }
        return nil
    }
    var failure: String? { setupIssue ?? stepProblem?.message }
    var summary: String { steps.map { $0.tool.name }.joined(separator: " → ") }

    /// Kept only in the presenting editor, never serialized in a recipe.
    /// Previous outputs are protected by the same session as the input copies.
    struct Interruption: Identifiable, LocalizedError {
        let id = UUID()
        let recipe: Recipe
        let index: Int
        let inputs: [URL]
        let earlierMiss: Bool
        let reason: String
        var archiveTree: ArchiveEngine.Tree? = nil
        var pageSources: PageSources?
        var jobs = [DocumentJob]()
        // A thrown Swift error may be bridged and retained beyond its catch.
        // Until a session actually accepts the checkpoint it must only borrow
        // the writer's references. The error is not the owner of any folder.
        var borrowed = [DocumentJobScope.Scope]()

        mutating func retainInputs(from candidates: [DocumentJob]) {
            let owners = candidates + borrowed.compactMap(\.job)
            borrowed.removeAll()
            for job in owners where inputs.contains(where: job.contains) && !jobs.contains(where: { $0 === job }) {
                jobs.append(job)
            }
        }

        var step: DocumentStep { recipe.steps[index] }
        var errorDescription: String? {
            guard recipe.steps.indices.contains(index) else { return DocumentIssue.invalid.localizedDescription }
            return tr("第 \(index + 1) 步「\(step.tool.name)」未完成。", "Step \(index + 1) failed (\(step.tool.name)).")
                + " " + reason
        }

        private func replacingStep(_ replacement: DocumentStep) throws -> Recipe {
            guard recipe.steps.indices.contains(index), step.id == replacement.id, step.tool == replacement.tool
            else { throw DocumentIssue.invalid }
            var updated = recipe
            updated.steps[index] = replacement
            return updated
        }

        func afterCancelledRetry(_ replacement: DocumentStep) -> Self {
            guard let updated = try? replacingStep(replacement) else { return self }
            return Self(recipe: updated, index: index, inputs: inputs, earlierMiss: earlierMiss,
                        reason: tr("已取消本次重试，修改的参数已保留。", "Retry cancelled. Your edits are kept for this run."),
                        archiveTree: archiveTree, pageSources: pageSources, jobs: jobs, borrowed: borrowed)
        }

        func resume(_ replacement: DocumentStep, folder: URL, progress: Progress) async throws -> DocumentProduct {
            try PDFProcessor.check(progress)
            let updated = try replacingStep(replacement)
            return try await updated.run(inputs, folder: folder, progress: progress, from: index,
                                         missed: earlierMiss, archiveTree: archiveTree,
                                         sources: pageSources, inputJobs: jobs)
        }
    }

    func run(_ input: [URL], folder: URL, progress: Progress) async throws -> DocumentProduct {
        try await run(input, folder: folder, progress: progress, from: 0, missed: false)
    }

    private func run(_ input: [URL], folder: URL, progress: Progress, from start: Int, missed: Bool,
                     archiveTree: ArchiveEngine.Tree? = nil, sources: PageSources? = nil,
                     inputJobs: [DocumentJob] = []) async throws -> DocumentProduct {
        try PDFProcessor.check(progress)
        if let failure { throw DocumentIssue(failure, failure) }
        guard !input.isEmpty, steps.indices.contains(start) else { throw DocumentIssue.invalid }
        var result = DocumentProduct(files: input, earlierMiss: missed,
                                     pageSources: sources ?? PageSources(originals: input))
        result.retainInputs(from: inputJobs)
        var stages = [URL]()
        var keepStages = false
        defer {
            // A run can share its parent folder with a preview or a retry.
            // Cancellation owns only the stages created by this invocation.
            if !keepStages { stages.forEach(DocumentDisk.clean) }
        }
        var tree = archiveTree
        progress.totalUnitCount = Int64(steps.count)
        progress.completedUnitCount = Int64(start)
        for i in start..<steps.count {
            try PDFProcessor.check(progress)
            let step = steps[i]
            // A retry cannot change the selected URLs or their format.
            // Return to selection before allocating any work for this step.
            for (offset, file) in result.files.enumerated() {
                try PDFProcessor.check(progress)
                guard step.tool.accepts(file) else {
                    throw DocumentIssue("第 \(i + 1) 步「\(step.tool.name)」不支持第 \(offset + 1) 个文件，请重新选择。",
                                        "Step \(i + 1) (\(step.tool.name)) cannot use file \(offset + 1). Choose another file.")
                }
                if step.tool == .rename && i == start {
                    // With no preceding stage the input has not been verified.
                    do { try DocumentDisk.verify(file) }
                    catch is CancellationError { throw CancellationError() }
                    catch {
                        try PDFProcessor.check(progress)
                        throw DocumentIssue("无法读取第 \(offset + 1) 个文件，请重新选择。",
                                            "Cannot read file \(offset + 1). Choose another file.")
                    }
                }
            }
            if step.tool == .rename || (step.tool == .compress && i > 0 && steps[i - 1].tool == .compose) {
                // Naming happens on publish. A composer immediately followed by
                // compression has already applied the requested byte limit.
                progress.completedUnitCount += 1
                continue
            }
            let stage = folder.appending(path: "stage-\(i)-\(UUID().uuidString)")
            let previous = result
            let previousTree = tree
            do {
                let out = try DocumentDisk.directory(stage)
                var configured = step
                if step.tool == .compose, i + 1 < steps.count, steps[i + 1].tool == .compress {
                    configured.target = steps[i + 1].target
                }
                let child = Progress(totalUnitCount: 1)
                progress.addChild(child, withPendingUnitCount: 1)
                // Only a direct ZIP round trip has a verified directory tree.
                // Other steps operate on files and must not inherit old paths.
                tree = nil
                if step.tool == .unzip, i + 1 < steps.count, steps[i + 1].tool == .zip {
                    let batch = try ArchiveEngine.extractBatch(previous.files, into: out, progress: child)
                    result = batch.product
                    tree = batch.tree
                } else if step.tool == .zip, i > 0, steps[i - 1].tool == .unzip {
                    guard let previousTree else { throw DocumentIssue.invalid }
                    let files = try ArchiveEngine.pack(previous.files, into: out, progress: child, tree: previousTree)
                    result = DocumentProduct(files: files)
                } else {
                    result = try await configured.run(previous.files, in: out, progress: child,
                                                      sources: previous.pageSources)
                }
                if previous.missed { result.earlierMiss = true }
                for file in result.files {
                    try PDFProcessor.check(progress)
                    try DocumentDisk.verify(file)
                }
                try PDFProcessor.check(progress)
                result.retainInputs(from: inputJobs)
                // Only retire stages made by this invocation, and only after
                // the next step has verified its files. A retry's inputs can
                // belong to an independently held checkpoint in this folder.
                stages.append(stage)
                let paths = result.referencedFiles
                stages.removeAll { candidate in
                    let directory = candidate.pathComponents
                    guard !paths.contains(where: { $0.pathComponents.starts(with: directory) }) else { return false }
                    DocumentDisk.clean(candidate)
                    return true
                }
                if child.completedUnitCount < child.totalUnitCount {
                    child.completedUnitCount = child.totalUnitCount
                }
            } catch {
                DocumentDisk.clean(stage)
                if error is CancellationError || progress.isCancelled || Task.isCancelled { throw CancellationError() }
                var failure = Interruption(recipe: self, index: i, inputs: previous.files, earlierMiss: previous.missed,
                                           reason: error.localizedDescription, archiveTree: previousTree,
                                           pageSources: previous.pageSources)
                failure.borrowed = previous.jobs.map(DocumentJobScope.Scope.init)
                keepStages = true
                throw failure
            }
        }
        try PDFProcessor.check(progress)
        progress.completedUnitCount = progress.totalUnitCount
        try PDFProcessor.check(progress)
        keepStages = true
        return result
    }
}

struct WorkflowShelf: View {
    @State private var library = DocumentLibrary()
    @State private var store = WorkflowStore(
        file: URL.applicationSupportDirectory.appending(path: "DocumentWorkflows").appending(path: "Recipes.json"))
    @State private var draft: Recipe?
    @State private var error: String?
    @State private var removing: Recipe?
    @State private var pendingRun: WorkflowStore.RunCheck?
    var body: some View {
        @Bindable var library = library
        List {
            if let issue = store.issue {
                Section {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                    Button(tr("重新加载工作流", "Reload Workflows")) { store.reload() }
                }
            }
            if !store.recipes.isEmpty {
                Section("我的工作流") {
                    ForEach(store.recipes) { recipe in
                        entry(recipe, saved: true).swipeActions {
                            if store.canWrite { Button("删除", role: .destructive) { removing = recipe } }
                        }
                    }
                }
            }
            Section("从模板开始") {
                ForEach(Recipe.examples) { recipe in entry(recipe, saved: false) }
            }
            Section { DocumentIntentsHelp() }
        }
        .toolboxList()
        .disabled(pendingRun != nil)
        .navigationTitle("工作流")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $library.selection) { request in
            Composer(launch: request).environment(library)
        }
        .toolbar {
            Button("新建", systemImage: "plus") { draft = Recipe(name: "", steps: []) }
                .disabled(!store.canWrite)
        }
        .sheet(item: $draft) { recipe in
            RecipeEditor(recipe: recipe, store: $store)
        }
        .alert(
            "删除这条工作流？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { item in
            Button("删除", role: .destructive) {
                do { try store.remove(item.id) }
                catch { self.error = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        } message: { item in
            Text(verbatim: item.name)
        }
        .onAppear { if draft == nil && removing == nil { store.reload() } }
        .task(id: pendingRun?.id) {
            guard let request = pendingRun else { return }
            let matches = await request.matchesDisk()
            guard !Task.isCancelled, request.id == pendingRun?.id else { return }
            pendingRun = nil
            guard draft == nil, removing == nil, library.selection == nil,
                  let recipe = store.checkedRecipe(request, matches: matches),
                  let lead = recipe.steps.first?.tool else { return }
            library.selection = DocumentLaunch(tool: lead, recipe: recipe)
        }
        .onDisappear { pendingRun = nil }
        .problem($error)
    }
    private func entry(_ item: Recipe, saved: Bool) -> some View {
        let lead = item.steps.first?.tool
        let owner = lead.map { Tool.owner(of: $0) }
        let issue = item.failure
        return HStack(spacing: 14) {
            Button {
                guard draft == nil, library.selection == nil else { return }
                var copy = item
                if !saved { copy.id = UUID() }
                draft = copy
            } label: {
                HStack(spacing: 14) {
                    CategoryIcon(symbol: lead?.symbol ?? "square.stack.3d.up",
                                 category: owner?.category ?? .slate)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                        if let issue {
                            Label(issue, systemImage: "exclamationmark.triangle")
                                .font(.subheadline).foregroundStyle(Color.toolboxDanger)
                        } else {
                            Text(item.summary).font(.subheadline).foregroundStyle(Color.toolboxDetail)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(!store.canWrite)
            Button {
                guard pendingRun == nil, draft == nil, removing == nil, library.selection == nil,
                      issue == nil, let lead else { return }
                if saved {
                    pendingRun = store.checkBeforeRunning(item.id)
                } else {
                    library.selection = DocumentLaunch(tool: lead, recipe: item)
                }
            } label: {
                Group {
                    if saved && pendingRun?.recipeID == item.id {
                        ProgressView()
                    } else {
                        Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Color.toolboxTint)
                    }
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).disabled(issue != nil || (saved && !store.canWrite))
            .accessibilityLabel("运行" + item.name)
        }
        .padding(.vertical, 2)
    }
}
struct RecipeEditor: View {
    @State var recipe: Recipe
    @Binding var store: WorkflowStore
    @State private var edited = false
    @State private var confirmDiscard = false
    @State private var saved = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    // Track nested option edits as well as changes to the step list, without
    // serializing a recipe on each keystroke or slider movement.
    private var edits: Binding<Recipe> {
        Binding(get: { recipe }, set: { recipe = $0; edited = true })
    }

    private func save() {
        guard !saved else { return }
        do {
            if store.canWrite { try store.save(recipe) }
            else { try store.saveCopyAfterReload(recipe) }
            saved = true
            dismiss()
        } catch {
            edited = true
            if (error as? CocoaError)?.code == .fileWriteOutOfSpace {
                self.error = tr("可用空间不足，草稿仍在。请腾出空间后重试。",
                                "Your draft is still open. Free up some storage and try again.")
            } else {
                self.error = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private func row(_ step: Binding<DocumentStep>, problem: (id: UUID, message: String)?) -> some View {
        let value = step.wrappedValue
        let label = VStack(alignment: .leading, spacing: 4) {
            Label(value.tool.name, systemImage: value.tool.symbol)
            if let problem, problem.id == value.id {
                Text(problem.message).font(.footnote).foregroundStyle(Color.toolboxDanger)
            }
        }
        if value.requiresSeparateSignature {
            // Keep deletion available without opening the signature editor.
            label
        } else {
            NavigationLink {
                Form { RecipeStepOptions(step: step) }.navigationTitle(value.tool.name)
            } label: { label }
        }
    }

    var body: some View {
        let problem = recipe.stepProblem
        let setupIssue = recipe.setupIssue
        NavigationStack {
            Form {
                if !store.canWrite {
                    Label(tr("草稿仍在。另存副本会重新读取列表，保留已有工作流。",
                             "Your draft is still here. Save a Copy reloads the list and keeps existing workflows."),
                          systemImage: "exclamationmark.triangle").font(.footnote)
                }
                TextField("工作流名称", text: edits.name)
                Section {
                    ForEach(edits.steps) { $step in
                        row($step, problem: problem)
                    }
                    .onMove { edits.steps.wrappedValue.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { edits.steps.wrappedValue.remove(atOffsets: $0) }
                } header: {
                    HStack {
                        Text("处理步骤")
                        Spacer()
                        EditButton()
                    }
                }
                Menu {
                    ForEach(DocumentTool.stepGroups, id: \.title) { group in
                        Section(group.title) {
                            ForEach(group.tools) { tool in
                                Button(tool.name, systemImage: tool.symbol) {
                                    edits.steps.wrappedValue.append(
                                        DocumentStep(
                                            tool: tool, target: tool == .compress ? 2_000_000 : 0,
                                            style: tool == .filter ? .enhance : .original,
                                            wordMode: tool == .word ? .mixed : nil))
                                }
                            }
                        }
                    }
                } label: {
                    Label("添加步骤", systemImage: "plus.circle")
                }
                if let setupIssue {
                    Text(setupIssue).foregroundStyle(.secondary)
                } else if problem == nil {
                    Label("完成后预览、命名与分享", systemImage: "square.and.arrow.up").font(.footnote)
                }
            }
            .navigationTitle("编辑工作流")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        if edited { confirmDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.canWrite ? tr("保存", "Save") : tr("另存副本", "Save a Copy"), action: save)
                        .disabled(setupIssue != nil || problem != nil || saved)
                }
            }
            .confirmationDialog(tr("放弃未保存的更改？", "Discard unsaved changes?"),
                                isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button(tr("放弃更改", "Discard Changes"), role: .destructive) { dismiss() }
                Button(tr("继续编辑", "Keep Editing"), role: .cancel) {}
            }
            .problem($error)
        }
        .interactiveDismissDisabled(edited)
    }
}

struct RecipeStepOptions: View {
    @Binding var step: DocumentStep
    var files: [URL] = []

    var body: some View {
        LabeledContent("输出", value: step.tool.output?.localizedDescription ?? "取决于内容")
        if step.tool == .compose {
            Picker("纸张", selection: $step.paper) {
                ForEach(Paper.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if step.paper != .fit { Toggle("横向", isOn: $step.horizontal) }
        }
        if step.tool == .compress {
            TextField("目标字节数", value: $step.target, format: .number).keyboardType(.numberPad)
            Text("单位为字节，1 MB = 1,000,000 字节。").font(.caption)
        }
        if step.tool == .rename { TextField("前缀", text: $step.text) }
        ExtraOptions(step: $step, files: files)
    }
}

/// Changes made here apply to this run only. Closing leaves the selected
/// source files in place so a different file can be chosen instead.
struct WorkflowRecovery: View {
    let failure: Recipe.Interruption
    @State private var step: DocumentStep
    @State private var resuming = false
    let resume: (DocumentStep) -> Void
    @Environment(\.dismiss) private var dismiss

    init(failure: Recipe.Interruption, resume: @escaping (DocumentStep) -> Void) {
        self.failure = failure
        _step = State(initialValue: failure.step)
        self.resume = resume
    }

    var body: some View {
        let issue = step.recipeIssue
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: failure.reason)
                    if failure.index > 0 {
                        Label(tr("已完成 \(failure.index) 步。重试会沿用结果，返回则放弃这些临时结果。",
                                 "\(failure.index) of \(failure.recipe.steps.count) complete. Retry reuses those results. Back discards them."),
                              systemImage: "arrow.clockwise")
                        .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                RecipeStepOptions(step: $step, files: failure.inputs)
                if let issue {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                }
                Text(tr("调整仅用于本次运行。需要换文件时，请返回重新选择。",
                        "Changes apply to this run only. Go back to choose different files."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle(tr("第 \(failure.index + 1) 步 · ", "Step \(failure.index + 1) · ") + step.tool.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("返回", "Back")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("重试", "Retry")) {
                        guard !resuming else { return }
                        resuming = true
                        resume(step)
                    }.disabled(resuming || issue != nil)
                        .accessibilityIdentifier("workflow-retry")
                }
            }
        }
        .interactiveDismissDisabled(failure.index > 0)
    }
}
