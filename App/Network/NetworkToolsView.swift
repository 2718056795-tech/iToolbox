import SwiftUI

struct NetworkToolsView: View {
    @Environment(\.scenePhase) private var phase
    @StateObject private var model = NetworkChecksModel()
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            note("按整机物理接口差分，忽略 VPN 隧道的重复计数。前台监测时，10 秒内双向流量达到 50 MB 会提醒，每分钟最多一次。")
            Panel {
                Label("公网出口", systemImage: "globe.asia.australia").font(.headline)
                ForEach(NetworkFamily.allCases, id: \.self) { family in
                    Divider()
                    familyRow(family)
                }
                if model.running {
                    Button("停止查询", role: .cancel) { model.stop() }.buttonStyle(.bordered)
                } else {
                    Button("查询公网出口") { model.start() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("query-exit")
                }
                note("点击后分别向 IPinfo 查询，失败时依次尝试 IPW.cn 和 ipify。服务会看到本次请求的出口地址。使用代理或分流时，不同服务看到的出口可能不同。")
                if model.outcomes.values.contains(where: { !$0.attempts.isEmpty }) {
                    DisclosureGroup("查询详情") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(NetworkFamily.allCases, id: \.self) { family in
                                if let outcome = model.outcomes[family] {
                                    ForEach(outcome.attempts, id: \.source) { attempt in
                                        LabeledContent(family.rawValue + " · " + attempt.source.rawValue,
                                                       value: attempt.error?.message ?? "成功")
                                    }
                                }
                            }
                        }.font(.footnote).padding(.top, 6)
                    }.font(.subheadline)
                }
                if !model.history.entries.isEmpty {
                    Divider()
                    DisclosureGroup("出口变化记录") {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(model.history.entries) { entry in
                                Divider()
                                exitRow(entry)
                            }
                        }
                    }
                    note("仅在本机保存最近 20 条首次查询或地址变化记录。")
                }
                if let warning = model.storageWarning { note(warning) }
                if !model.history.entries.isEmpty || model.storageWarning != nil {
                    Button("清除记录", role: .destructive) { confirmClear = true }
                        .disabled(model.running)
                        .confirmationDialog("清除本机的所有出口记录？", isPresented: $confirmClear, titleVisibility: .visible) {
                            Button("全部清除", role: .destructive) { model.clearHistory() }
                        }
                }
            }
        }
        .onDisappear { model.stop() }
        .onChange(of: phase) { _, value in
            if value == .background { model.stop() }
        }
    }

    @ViewBuilder private func familyRow(_ family: NetworkFamily) -> some View {
        if let outcome = model.outcomes[family] {
            if let result = outcome.result {
                exitRow(result)
            } else {
                let reasons = Set(outcome.attempts.compactMap { $0.error?.message })
                LabeledContent(family.rawValue, value: (reasons.count == 1 ? reasons.first : nil) ?? "未获取到地址")
                if family == .v6 {
                    note("当前网络或代理可能没有可用的 IPv6 出口。可展开查询详情查看各服务的结果。")
                } else {
                    note("请检查应用联网权限和代理分流设置，或稍后再试。")
                }
            }
        } else {
            HStack {
                Text(family.rawValue)
                Spacer()
                if model.running {
                    ProgressView().controlSize(.small)
                    note("查询中…")
                } else {
                    note("—")
                }
            }
        }
    }

    private func exitRow(_ entry: NetworkExit) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(entry.family.rawValue)   \(entry.date.formatted(date: .abbreviated, time: .standard))")
                .font(.caption).foregroundStyle(.secondary)
            Text(verbatim: entry.ip).font(.body.monospaced()).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).privacySensitive()
            if entry.place != "—" || entry.carrier != "—" {
                note([entry.place, entry.carrier].filter { $0 != "—" }.joined(separator: " · "))
            } else {
                note("本次仅获取到地址，暂无地区或运营商信息。")
            }
            if let source = entry.provider {
                Text("来源 · " + source).font(.caption).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ title: String) -> some View {
        Text(title).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
