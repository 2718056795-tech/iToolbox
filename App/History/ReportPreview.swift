import SwiftUI

/// Freeze a single redacted snapshot so the share item always matches the preview.
struct ReportPreview: View {
    let entry: ChargeEntry
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var heightClass
    @State private var presentation = Presentation.data
    @State private var rendered: UIImage?
    @State private var failed = false
    @State private var attempt = 0
    #if DEBUG && targetEnvironment(simulator)
    @State private var sampleCheck = ""
    #endif

    private enum Presentation: Hashable { case data, image }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    #if DEBUG && targetEnvironment(simulator)
                    if ReportSample.requested {
                        Text("模拟器合成样本，仅供测试").font(.caption)
                    }
                    #endif
                    if typeSize.isAccessibilitySize {
                        presentationPicker.pickerStyle(.menu)
                    } else {
                        presentationPicker.pickerStyle(.segmented)
                    }
                    if presentation == .data {
                        reportData
                    } else if let rendered {
                        preview(Image(uiImage: rendered))
                    }
                    if rendered == nil { imageStatus }
                    Text("分享图片已隐藏充电日期和起止时间、充电头信息、线材与所有手动备注。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if !docksShare, let rendered { share(Image(uiImage: rendered)) }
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

    private var presentationPicker: some View {
        Picker("显示内容", selection: $presentation) {
            Text("报告数据").tag(Presentation.data)
            Text("报告图片").tag(Presentation.image)
        }
    }

    private var reportData: some View {
        let energy = HistoryText.energy(entry.input.wattHours)
        return Panel {
            VStack(alignment: .leading, spacing: 4) {
                Text("手机端输入能量").font(.subheadline).foregroundStyle(.secondary)
                Text(energy).font(.largeTitle.bold()).monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("手机端输入能量")
            .accessibilityValue(Text(energy))
            .accessibilityIdentifier("charge-report-energy")
            Divider()
            measurement("监测时长", HistoryText.clock(entry.duration), id: "charge-report-duration")
            measurement("峰值输入功率", HistoryText.watts(entry.input.peak), id: "charge-report-peak")
            measurement("平均输入功率", HistoryText.watts(entry.input.mean), id: "charge-report-average")
            measurement("有效功率时长", HistoryText.clock(entry.input.seconds), id: "charge-report-valid-time")
            measurement("监测事件", "\(entry.eventCount) 次", id: "charge-report-events")
            Divider()
            Text(entry.reportScopeNotice)
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func measurement(_ title: String, _ value: String, id: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).foregroundStyle(.secondary).fixedSize()
                Spacer(minLength: 0)
                Text(value).fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).foregroundStyle(.secondary)
                Text(value)
            }
        }
        .font(.body)
        .monospacedDigit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(value))
        .accessibilityIdentifier(id)
    }

    @ViewBuilder private var imageStatus: some View {
        if failed {
            VStack(alignment: .leading, spacing: 8) {
                Label("无法生成图片", systemImage: "photo")
                Button("重新生成") { attempt += 1 }
                    .buttonStyle(.bordered).controlSize(.large)
            }
        } else {
            ProgressView("正在生成报告图片").font(.subheadline)
        }
    }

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
            Text(entry.reportScopeNotice)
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
    var reportScopeNotice: String {
        reportPowerNotice ?? "只统计前台监测到的有效输入区间。平均功率按有效时间加权，缺失数据以 — 表示。"
    }

    var reportPowerNotice: String? {
        guard !HistoryText.hasPowerMetrics(self) else { return nil }
        if input.peak?.isFinite == true { return "有效功率时长不足，无法计算平均功率或能量。" }
        return "本次监测未获取有效输入功率。"
    }
}
