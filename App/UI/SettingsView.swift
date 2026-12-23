import SwiftUI

struct SettingsView: View {
    let bridge: DisplayBridge
    @Environment(\.dismiss) private var dismiss
    @AppStorage("layout") private var stored = ""
    @AppStorage("appearance") private var appearance = 0

    private var layout: Layout { Layout(stored: stored) }

    var body: some View {
        NavigationStack {
            Form {
                Section("外观") {
                    Picker("外观", selection: $appearance) {
                        Text("跟随系统").tag(0)
                        Text("浅色").tag(1)
                        Text("深色").tag(2)
                    }.pickerStyle(.segmented)
                }
                Section {
                    ForEach(layout.order) { card in
                        Toggle(card.title, isOn: Binding(get: {
                            !layout.hidden.contains(card)
                        }, set: { show in
                            var updated = layout
                            if show { updated.hidden.remove(card) }
                            else { updated.hidden.insert(card) }
                            stored = updated.stored
                        }))
                    }.onMove { source, index in
                        var updated = layout
                        updated.order.move(fromOffsets: source, toOffset: index)
                        stored = updated.stored
                    }
                    Button("恢复默认布局") { stored = Layout().stored }
                } header: {
                    Text("首页卡片")
                } footer: {
                    Text("拖动右侧手柄调整顺序。隐藏卡片不会停止前台采样。")
                }
                .environment(\.editMode, .constant(.active))
                DisplaySection(bridge: bridge)
                Section("关于 iToolbox") {
                    Text("充电和温度数据保留在本机。仅当你开启无线 U 盘时，应用才会在局域网内监听文件传输请求。")
                    Text("仅在使用链接下载时访问来源网站和媒体服务器。X 帖子通过 FxTwitter 查询帖子编号，下载文件由你选择保存位置。")
                    Text("部分传感器依赖非公开接口。系统未提供或无法可靠判断时显示“—”。进入后台会结束本段监测。")
                    NavigationLink("开源许可与致谢") {
                        List {
                            ForEach(["NOTICE", "MiniWatts-LICENSE", "MiniWatts-NOTICE"], id: \.self) { name in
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
                }.font(.subheadline)
            }
            .toolboxList()
            .navigationTitle("设置")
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
}
