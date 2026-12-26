import SwiftUI

struct SettingsView: View {
    let bridge: DisplayBridge
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("appearance") private var appearance = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("外观") {
                    if typeSize.isAccessibilitySize {
                        appearancePicker.pickerStyle(.menu)
                    } else {
                        appearancePicker.pickerStyle(.segmented)
                    }
                }
                DisplaySection(bridge: bridge)
                Section("关于 iToolbox") {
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
                    NavigationLink("开源许可与致谢") {
                        List {
                            ForEach(["NOTICE", "MiniWatts-LICENSE", "MiniWatts-NOTICE",
                                     "WhisperCpp-LICENSE", "Whisper-LICENSE", "ggml-LICENSE",
                                     "Three-LICENSE", "OCCT-LICENSE", "OCCT-EXCEPTION"], id: \.self) { name in
                                if let url = Bundle.main.url(forResource: name, withExtension: "txt"),
                                   let text = try? String(contentsOf: url, encoding: .utf8) {
                                    NavigationLink(name) {
                                        ScrollView { Text(verbatim: text).font(.footnote).textSelection(.enabled).padding() }
                                            .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
                                    }
                                }
                            }
                        }.toolboxList().navigationTitle("开源许可与致谢")
                    }
                }
            }
            .toolboxList()
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if #available(iOS 26.0, *) {
                        Button("完成") { dismiss() }.buttonStyle(.glassProminent)
                    } else {
                        Button("完成") { dismiss() }
                    }
                }
            }
        }
        .tint(Color.toolboxTint)
        .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
    }

    private var appearancePicker: some View {
        Picker("外观", selection: $appearance) {
            Text("跟随系统").tag(0)
            Text("浅色").tag(1)
            Text("深色").tag(2)
        }
    }
}
