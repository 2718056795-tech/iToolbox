import SwiftUI

/// Freeze a single redacted snapshot so the share item always matches the preview.
struct ReportPreview: View {
    let entry: ChargeEntry
    @Environment(\.dismiss) private var dismiss
    @State private var rendered: UIImage?
    @State private var failed = false
    #if DEBUG && targetEnvironment(simulator)
    @State private var sampleCheck = ""
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    #if DEBUG && targetEnvironment(simulator)
                    if ReportSample.requested {
                        Text("模拟器合成样本，仅供测试").font(.caption)
                    }
                    #endif
                    if let rendered {
                        let image = Image(uiImage: rendered)
                        image.resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                            .accessibilityLabel(Text(spokenSummary))
                            #if DEBUG && targetEnvironment(simulator)
                            .accessibilityIdentifier("charge-report-image")
                            .accessibilityValue(sampleCheck)
                            #endif
                        Text("图片已隐藏时间、充电头信息、线材与所有手动备注。")
                            .font(.footnote).foregroundStyle(.secondary)
                        ShareLink(item: image, preview: SharePreview("充电报告", image: image)) {
                            Label("分享报告图片", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderedProminent)
                        #if DEBUG && targetEnvironment(simulator)
                        .accessibilityIdentifier("charge-report-share")
                        #endif
                    } else if failed {
                        ContentUnavailableView("无法生成图片", systemImage: "photo",
                                               description: Text("请关闭预览并稍后重试。"))
                    } else {
                        ProgressView("正在生成报告")
                    }
                }
                .padding()
            }
            .background(ToolboxBackdrop())
            .navigationTitle("报告预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .onAppear {
                let image = render(entry)
                #if DEBUG && targetEnvironment(simulator)
                if ReportSample.requested { sampleCheck = ReportSample.check(image, render: render) }
                #endif
                rendered = image
                failed = image == nil
            }
        }
    }

    private var spokenSummary: String {
        [
            "充电报告",
            "手机端输入能量 \(HistoryText.energy(entry.input.wattHours))",
            "监测时长 \(HistoryText.clock(entry.duration))",
            "峰值输入功率 \(HistoryText.watts(entry.input.peak))",
            "平均输入功率 \(HistoryText.watts(entry.input.mean))",
            "有效功率时长 \(HistoryText.clock(entry.input.seconds))",
            "监测事件 \(entry.eventCount) 次"
        ].joined(separator: "，")
    }

    @MainActor
    private func render(_ entry: ChargeEntry) -> UIImage? {
        let renderer = ImageRenderer(content: ReportCard(entry: entry))
        renderer.scale = 3
        return renderer.uiImage
    }
}

private struct ReportCard: View {
    let entry: ChargeEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Label("iToolbox", systemImage: "bolt.circle.fill").font(.headline)
                Spacer()
                Text("充电报告").fontWeight(.semibold)
            }
            .foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 6) {
                Text("手机端输入能量").font(.subheadline).foregroundStyle(.secondary)
                Text(HistoryText.energy(entry.input.wattHours))
                    .monospacedDigit().font(.system(size: 42, weight: .bold))
            }
            Divider()
            VStack(spacing: 12) {
                LabeledContent("监测时长", value: HistoryText.clock(entry.duration))
                LabeledContent("峰值输入功率", value: HistoryText.watts(entry.input.peak))
                LabeledContent("平均输入功率", value: HistoryText.watts(entry.input.mean))
                LabeledContent("有效功率时长", value: HistoryText.clock(entry.input.seconds))
                LabeledContent("监测事件", value: String(entry.eventCount))
            }
            .monospacedDigit()
            Divider()
            Text("只统计前台监测到的有效输入区间。平均功率按有效时间加权，缺失数据以 — 表示。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(26)
        .frame(width: 380)
        .background(Color(uiColor: .systemBackground))
        .environment(\.colorScheme, .light)
        .dynamicTypeSize(.large)
    }
}
