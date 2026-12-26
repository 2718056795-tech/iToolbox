import SwiftUI

/// Freeze a single redacted snapshot so the share item always matches the preview.
struct ReportPreview: View {
    let entry: ChargeEntry
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var rendered: UIImage?
    @State private var failed = false
    @State private var attempt = 0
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
                        if typeSize.isAccessibilitySize {
                            Panel {
                                Text("充电报告").font(.headline).accessibilityAddTraits(.isHeader)
                                ChargeSummary(entry: entry)
                                LabeledContent("监测事件", value: "\(entry.eventCount) 次")
                                if let notice = entry.reportPowerNotice {
                                    Text(notice).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                            DisclosureGroup("报告图片") {
                                preview(image).accessibilityHidden(true)
                                    .padding(.top, 8)
                            }
                        } else {
                            preview(image)
                        }
                        Text("图片已隐藏充电日期和起止时间、充电头信息、线材与所有手动备注。")
                            .font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if !docksShare { share(image) }
                    } else if failed {
                        ContentUnavailableView {
                            Label("无法生成图片", systemImage: "photo")
                        } actions: {
                            Button("重新生成") { attempt += 1 }
                                .buttonStyle(.bordered).controlSize(.large)
                        }
                    } else {
                        ProgressView("正在生成报告")
                    }
                }
                .padding()
            }
            .toolboxBottomBar(visible: docksShare && rendered != nil) {
                if let rendered { share(Image(uiImage: rendered)) }
            }
            .background(ToolboxBackdrop())
            .navigationTitle("报告预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .task(id: attempt) { await prepareReport() }
        }
    }

    private var docksShare: Bool { !typeSize.isAccessibilitySize && heightClass != .compact }

    private func preview(_ image: Image) -> some View {
        image.resizable().scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .accessibilityLabel(Text(spokenSummary))
            #if DEBUG && targetEnvironment(simulator)
            .accessibilityIdentifier("charge-report-image")
            .accessibilityValue(sampleCheck)
            #endif
    }

    private func share(_ image: Image) -> some View {
        ShareLink(item: image, preview: SharePreview("充电报告", image: image)) {
            Label("分享报告图片", systemImage: "square.and.arrow.up")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.black.opacity(0.85))
                .frame(maxWidth: .infinity, minHeight: 24)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(Color.toolboxGlow)
        .controlSize(.large)
        #if DEBUG && targetEnvironment(simulator)
        .accessibilityIdentifier("charge-report-share")
        #endif
    }

    @MainActor private func prepareReport() async {
        guard rendered == nil else { return }
        failed = false
        await Task.yield()
        guard !Task.isCancelled else { return }
        let image = render(entry)
        #if DEBUG && targetEnvironment(simulator)
        if ReportSample.requested { sampleCheck = ReportSample.check(image, render: render) }
        #endif
        rendered = image
        failed = image == nil
    }

    private var spokenSummary: String {
        ([
            "充电报告",
            "手机端输入能量 \(HistoryText.energy(entry.input.wattHours))",
            "监测时长 \(HistoryText.clock(entry.duration))",
            "峰值输入功率 \(HistoryText.watts(entry.input.peak))",
            "平均输入功率 \(HistoryText.watts(entry.input.mean))",
            "有效功率时长 \(HistoryText.clock(entry.input.seconds))",
            "监测事件 \(entry.eventCount) 次"
        ] + [entry.reportPowerNotice].compactMap { $0 }).joined(separator: "，")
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
            .foregroundStyle(Color.toolboxTint)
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
            Text(entry.reportPowerNotice ?? "只统计前台监测到的有效输入区间。平均功率按有效时间加权，缺失数据以 — 表示。")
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

private extension ChargeEntry {
    var reportPowerNotice: String? {
        guard !HistoryText.hasPowerMetrics(self) else { return nil }
        if input.peak?.isFinite == true { return "有效功率时长不足，无法计算平均功率或能量。" }
        return "本次监测未获取有效输入功率。"
    }
}
