import SwiftUI

struct NetworkToolsView: View {
    @Environment(\.scenePhase) private var phase
    @StateObject private var model = NetworkChecksModel()
    @State private var confirmClear = false
    @State private var confirmSpeed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("按整机物理接口差分，忽略 VPN 隧道的重复计数。前台监测时，10 秒内双向流量达到 50 MB 会提醒，每分钟最多一次。")
                .font(.footnote).foregroundStyle(.secondary)
            exitPanel
            speedPanel
            wifiPanel
        }
        .onAppear { model.watchPath() }
        .onDisappear { model.leave() }
        .onChange(of: phase) { _, value in
            if value != .active { model.stop() }
        }
    }

    private var exitPanel: some View {
        Panel {
            Label("公网出口", systemImage: "globe.asia.australia").font(.headline)
            note("点击后分别向 IPinfo 查询 IPv4 与 IPv6。地区和运营商按出口地址估算，可能对应代理。仅在本机保留最近 20 条首次查询或地址变化记录。")
            forExits
            action(.exit, "查询公网出口")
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
            }
            if let warning = model.storageWarning { note(warning) }
            if !model.history.entries.isEmpty || model.storageWarning != nil {
                Button("清除记录", role: .destructive) { confirmClear = true }
                    .disabled(model.running == .exit)
                    .confirmationDialog("清除本机的所有出口记录？", isPresented: $confirmClear, titleVisibility: .visible) {
                        Button("全部清除", role: .destructive) { model.clearHistory() }
                    }
            }
        }
    }

    private var forExits: some View {
        ForEach(NetworkFamily.allCases, id: \.self) { family in
            if let result = model.exits[family] {
                exitRow(result)
            } else {
                LabeledContent(family.rawValue, value: "—")
            }
        }
    }

    private func exitRow(_ entry: NetworkExit) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(entry.family.rawValue)   \(entry.date.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
            Text(entry.ip).font(.body.monospaced()).fixedSize(horizontal: false, vertical: true)
            note("\(entry.place)\n\(entry.carrier)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var speedPanel: some View {
        Panel {
            Label("负载延迟对比", systemImage: "speedometer").font(.headline)
            note("使用 Cloudflare 测速，下载 8 MB，上传 4 MB 测试数据，另有协议开销。测量 HTTPS 小请求的耗时中位数，负载阶段只统计在传输请求期间完成的样本。")
            ForEach(NetworkService.Phase.allCases, id: \.self) { phase in
                let result = model.comparison[phase]
                VStack(alignment: .leading, spacing: 3) {
                    LabeledContent(phase.rawValue, value: milliseconds(result?.latency))
                        .monospacedDigit()
                    if let result {
                        let speed = result.megabits.map { String(format: "  ·  %.2f Mbps", $0) } ?? ""
                        note("\(result.samples) 个有效样本\(speed)")
                    }
                }
            }
            action(.speed, "开始测速（约 12 MB）")
                .confirmationDialog("可能使用蜂窝流量，确认消耗约 12 MB 加协议开销？", isPresented: $confirmSpeed, titleVisibility: .visible) {
                    Button("开始测速") { model.start(.speed) }
                }
        }
    }

    private var wifiPanel: some View {
        Panel {
            Label("Wi-Fi 稳定性", systemImage: "wifi").font(.headline)
            note("共 20 轮，每轮结束后间隔 1 秒。通过 Wi-Fi 向 Cloudflare 发起 HTTPS 小请求，不使用蜂窝回退。断连按系统路径变化统计，请求失败不等于网络丢包。")
            let stats = model.stability
            if stats.checked > 0 || model.running == .wifi {
                LabeledContent("延迟中位数", value: milliseconds(NetworkInterval.median(stats.successes)))
                LabeledContent("请求失败", value: "\(stats.failures) / \(stats.successes.count + stats.failures)")
                LabeledContent("断连", value: "\(stats.disconnections) 次")
                if stats.skipped > 0 { note("Wi-Fi 不可用，已跳过 \(stats.skipped) 轮。") }
            }
            action(.wifi, "开始检测")
        }
    }

    @ViewBuilder
    private func action(_ check: NetworkChecksModel.Check, _ title: String) -> some View {
        if let status = model.progress[check] { note(status) }
        if model.running == check {
            HStack {
                ProgressView()
                Button("停止", role: .cancel) { model.stop() }.buttonStyle(.bordered)
            }
        } else {
            Button(title) {
                if check == .speed { confirmSpeed = true }
                else { model.start(check) }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.running != nil)
        }
    }

    private func milliseconds(_ value: Double?) -> String {
        value.map { String(format: "%.1f ms", $0) } ?? "—"
    }

    private func note(_ title: String) -> some View {
        Text(title).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
