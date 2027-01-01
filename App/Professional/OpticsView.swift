import SwiftUI

private struct LensPrescription: Sendable {
    let filename: String
    let document: OpticsDocument
    let section: LensSection
    let trace: LensTrace
    let objectNumber: Int?
    let imageNumber: Int?

    static func load(_ file: ImportItem) async throws -> Self {
        let folder = try MediaFolder()
        defer { withExtendedLifetime(folder) {} }
        let copy = try await file.copy(into: folder.url)
        try Task.checkCancellation()
        let parsing = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let data = try Data(contentsOf: copy.url, options: .mappedIfSafe)
            let document = try OpticsDocument.read(data, extension: copy.url.pathExtension)
            try Task.checkCancellation()
            let section = LensSection(document)
            try Task.checkCancellation()
            return Self(filename: copy.name, document: document, section: section, trace: LensTrace(document),
                        objectNumber: document.surfaces.first(where: \.isObject)?.number,
                        imageNumber: document.surfaces.first(where: \.isImage)?.number)
        }
        return try await withTaskCancellationHandler {
            try await parsing.value
        } onCancel: {
            parsing.cancel()
        }
    }
}

struct OpticsView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let resultInset: CGFloat = 16
    @State private var prescription: LensPrescription?
    @State private var route: ImportRoute?
    @State private var format = ImportFormat.zemax
    @State private var selected: Int?
    @State private var chartSelection: Int?
    @State private var dataGroup = LensDataGroup.prescription
    @State private var changingFile = false
    @State private var issue: String?
    @State private var work: Task<Void, Never>?
    @State private var status = ""
    @State private var openedSample = false
    private var busy: Bool { work != nil }

    var body: some View {
        Group {
            if let prescription, !changingFile {
                GeometryReader { geometry in
                    if geometry.size.height < 550 || typeSize >= .xxLarge {
                        ScrollViewReader { scroll in
                            ScrollView {
                                results(prescription, plotHeight: 172,
                                        inlineTableWidth: geometry.size.width - 2 * resultInset)
                            }
                            .onChange(of: chartSelection) { _, number in
                                if let number { scroll.scrollTo(LensDataView.anchor(for: number)) }
                            }
                        }
                    } else {
                        results(prescription, plotHeight: min(200, geometry.size.height * 0.31))
                    }
                }
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        ImportNotice(message: $issue)
                        inputs
                    }
                    .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
                    .disabled(busy)
                }
            }
        }
        .background(ToolboxBackdrop())
        .navigationTitle("光学文件")
        .navigationBarTitleDisplayMode(.inline)
        .tint(Color.toolboxTint)
        .loadedWorkspace(active: prescription != nil && !changingFile,
                         trashTitle: "清除当前镜头", trashIdentifier: "optics-trash",
                         back: {
                             prescription = nil
                             changingFile = false
                             selected = nil
                             chartSelection = nil
                         },
                         trash: {
                             prescription = nil
                             changingFile = false
                             selected = nil
                             chartSelection = nil
                         })
        .toolbar {
            if prescription != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(changingFile ? "取消" : "重新选择") {
                        changingFile.toggle()
                        issue = nil
                    }
                    .disabled(busy)
                }
            }
        }
        .toolboxBottomBar(visible: busy) {
            HStack {
                ProgressView()
                Text(status).font(.subheadline)
                Spacer()
                Button("取消") { work?.cancel() }.frame(minHeight: 44)
            }
        }
        .modifier(DocumentImport(route: $route, format: format, multiple: false, issue: $issue, receive: receive))
        .onExitTool { work?.cancel() }
        #if DEBUG && targetEnvironment(simulator)
        .onAppear {
            let multi = ProcessInfo.processInfo.arguments.contains("-itb-optics-rays-fixture")
            if !openedSample && (multi || ProcessInfo.processInfo.arguments.contains("-itb-optics-fixture")) {
                openedSample = true
                do {
                    let folder = try MediaFolder()
                    defer { withExtendedLifetime(folder) {} }
                    let url = folder.url.appendingPathComponent(multi ? "Relay.zmx" : "Coast.zmx")
                    try (multi ? Self.relay : Self.sample).write(to: url, atomically: true, encoding: .utf16)
                    receive([ImportItem.picked(url, format: .zemax)])
                } catch { issue = error.localizedDescription }
            }
        }
        #endif
    }

    private func results(_ prescription: LensPrescription, plotHeight: CGFloat,
                         inlineTableWidth: CGFloat? = nil) -> some View {
        let document = prescription.document
        let tableSelection = Binding<Int?>(get: { selected }, set: { number in
            chartSelection = nil
            selected = number
        })
        return VStack(spacing: 12) {
            LensSectionView(section: prescription.section, trace: prescription.trace,
                            warnings: document.warnings, selected: selected,
                            selectedObject: selected != nil && selected == prescription.objectNumber,
                            selectedImage: selected != nil && selected == prescription.imageNumber,
                            plotHeight: plotHeight) { number in
                selected = number
                chartSelection = number
            }
            LensDataView(document: document, filename: prescription.filename, selected: tableSelection,
                         group: $dataGroup, chartSelection: chartSelection, inlineWidth: inlineTableWidth)
        }
        .padding(.horizontal, resultInset).padding(.top, 12).padding(.bottom, 8)
    }

    private var inputs: some View {
        VStack(alignment: .leading, spacing: 16) {
            Panel {
                Label("镜头截面与面表", systemImage: "scope").font(.headline)
                GlassTabs("光学格式", selection: $format, options: [.zemax, .codeV],
                          title: { $0 == .zemax ? "Zemax" : "CODE V" },
                          identifier: { $0 == .zemax ? "optics-zemax" : "optics-codev" })
                    .onChange(of: format) { issue = nil }
                Text(format == .zemax
                     ? "查看顺序模式镜组、口径和材料。共轴透射镜头可在本机追迹光线。"
                     : "查看镜组、口径和材料。共轴透射镜头可在本机追迹光线。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button {
                    issue = nil
                    route = .singleFile
                } label: {
                    Label(format == .zemax ? "选择 ZMX 文件" : "选择 SEQ 文件", systemImage: "doc")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                .toolboxProminent().buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("optics-import")
            }
            Label("本机只读，支持 8 MiB 以内的 UTF-8 或 UTF-16 文本。请先将 ZOS、ZAR 或 LEN 文件导出为 ZMX 或 SEQ。", systemImage: "lock")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 8)
        }
    }

    private func receive(_ files: [ImportItem]) {
        guard files.count == 1, let file = files.first else { issue = "请一次选择一个光学文件。"; return }
        run("正在读取镜头处方…") {
            let result = try await LensPrescription.load(file)
            try Task.checkCancellation()
            selected = nil
            chartSelection = nil
            dataGroup = .prescription
            changingFile = false
            prescription = result
        }
    }

    private func run(_ label: String, action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        issue = nil
        status = label
        work = Task { @MainActor in
            defer { work = nil }
            do { try await action() }
            catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    private static let sample = """
    VERS 240101
    MODE SEQ
    NAME Coast 50
    UNIT MM
    ENPD 20
    WAVM 1 0.5876 1
    PWAV 1
    SURF 0
      CURV 0
      DISZ 4
    SURF 1
      TYPE STANDARD
      CURV 0
      DISZ 6
      DIAM 12
    SURF 2
      TYPE STANDARD
      STOP
      CURV 0.01923076923076923
      DISZ 4
      GLAS N-BK7
      DIAM 10
      CLAP 0 11
      MEMA 12
    SURF 3
      TYPE STANDARD
      CURV -0.01923076923076923
      DISZ 49
      DIAM 9
      CLAP 0 9.5
      MEMA 12
    SURF 4
      CURV 0
      DISZ 0
    """
    // Independent coaxial example for the simulator's interaction and visibility checks.
    private static let relay = """
    MODE SEQ
    UNIT MM
    WAVM 1 0.55 1
    PWAV 1
    FTYP 0 0 3
    YFLN 0 3 6
    SURF 0
      CURV 0
      DISZ INFINITY
    SURF 1
      CURV 0.037
      DISZ 5
      GLAS N-BK7
      DIAM 8
      CLAP 0 8.4
      MEMA 9
    SURF 2
      CURV -0.021
      DISZ 2.2
      GLAS N-SF5
      DIAM 7
      CLAP 0 7.4
      MEMA 9
    SURF 3
      CURV 0.013
      DISZ 8
      DIAM 6.9
      CLAP 0 7
      MEMA 9
    SURF 4
      CURV 0
      STOP
      DISZ 7
      DIAM 3.5
    SURF 5
      CURV 0.025
      DISZ 4
      GLAS N-BK7
      DIAM 6
      MEMA 7
    SURF 6
      CURV -0.034
      DISZ 22
      DIAM 6.5
      MEMA 7
    SURF 7
      CURV 0
      DIAM 9
    """
    #endif
}
