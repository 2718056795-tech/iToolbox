import SwiftUI

struct SettingsView: View {
    private enum Appearance: Int, CaseIterable {
        case system = 0, light = 1, dark = 2

        var title: String {
            switch self {
            case .system: return "跟随系统"
            case .light: return "浅色"
            case .dark: return "深色"
            }
        }
    }

    let bridge: DisplayBridge
    @Environment(\.dismiss) private var dismiss
    @AppStorage("document.pinned") private var pins = ""
    @State private var editingTools = false
    @AppStorage("appearance") private var appearance = Appearance.system
    @AppStorage(NoteDocumentOpening.preferenceKey) private var documentOpening = NoteDocumentOpening.initial

    var body: some View {
        NavigationStack {
            Form {
                Section("外观") {
                    GlassTabs("外观", selection: $appearance, options: Appearance.allCases, title: { $0.title })
                }
                Section {
                    Button { editingTools = true } label: {
                        Label(tr("编辑常用工具", "Edit Favorites"), systemImage: "star")
                    }
                    .accessibilityIdentifier("settings-favorites")
                }
                Section {
                    Picker("打开文档", selection: $documentOpening) {
                        Text("选中后确认").tag(NoteDocumentOpening.confirm)
                        Text("轻点即打开").tag(NoteDocumentOpening.tap)
                    }
                    .pickerStyle(.menu)
                    .accessibilityValue(documentOpening == .confirm ? Text("选中后确认") : Text("轻点即打开"))
                    .accessibilityIdentifier("notes-opening-mode")
                } header: {
                    Text("笔记与转写")
                } footer: {
                    Text("若轻点后没有打开文档，请取消，重新选择后点「打开」。")
                }
                #if STANDALONE
                DisplaySection(bridge: bridge)
                #endif
                Section("关于 Bench") {
                    if let version = Self.versionLabel {
                        LabeledContent("版本", value: version)
                            .monospacedDigit()
                            .accessibilityIdentifier("settings-version")
                    }
                    DisclosureGroup("隐私与数据处理") {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("充电和温度数据保留在本机。仅当你开启无线 U 盘时，应用才会在局域网内监听文件传输请求。")
                            Text("PDF、文档、字幕、摘要和转写均在本机处理。离线摘要可直接使用。下载云端文件、模型或语音包需要网络。")
                            Text("解析链接或生成链接笔记时会访问来源网站和媒体服务器。X 帖子通过 FxTwitter 查询帖子编号，下载文件由你选择保存位置。")
                            Text("部分传感器依赖非公开接口。系统未提供或无法可靠判断时显示“—”。进入后台会结束本段监测。")
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                    }
                    if Self.licenses.isEmpty {
                        Text("此安装包没有可读取的许可资料。").foregroundStyle(.secondary)
                    } else {
                        NavigationLink("开源许可与致谢") {
                            List(Self.licenses) { license in
                                NavigationLink(license.name) {
                                    ScrollView {
                                        Text(verbatim: license.text).font(.footnote).textSelection(.enabled).padding()
                                    }
                                    .navigationTitle(license.name).navigationBarTitleDisplayMode(.inline)
                                }
                            }
                            .toolboxList().navigationTitle("开源许可与致谢")
                        }
                    }
                }
            }
            .toolboxList()
            .sheet(isPresented: $editingTools) { FavoriteToolsEditor(stored: pins) }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if #available(iOS 26.0, *) {
                        Button("完成") { dismiss() }.toolboxProminent(glass: true)
                    } else {
                        Button("完成") { dismiss() }
                    }
                }
            }
        }
        .tint(Color.toolboxTint)
        .toolboxAppearance(appearance.rawValue)
    }

    private struct License: Identifiable {
        let name: String
        let text: String
        var id: String { name }
    }

    private static var versionLabel: String? {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String
        let build = info?["CFBundleVersion"] as? String
        switch (short, build) {
        case let (s?, b?) where !s.isEmpty && !b.isEmpty: return "\(s) (\(b))"
        case let (s?, _) where !s.isEmpty: return s
        case let (_, b?) where !b.isEmpty: return b
        default: return nil
        }
    }

    private static let licenses: [License] = [
        "NOTICE", "MiniWatts-LICENSE", "MiniWatts-NOTICE", "WhisperCpp-LICENSE", "Whisper-LICENSE",
        "ggml-LICENSE", "Three-LICENSE", "OCCT-LICENSE", "OCCT-EXCEPTION",
        "ParseVideo-LICENSE", "YTDLP-LICENSE", "FileType-LICENSE", "ZIPFoundation-LICENSE",
        "SevenZip-LICENSE", "Unrar-LICENSE", "UnRAR-C-LICENSE", "SWCompression-LICENSE"
    ].compactMap { name in
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty else { return nil }
        return License(name: name, text: text)
    }
}
