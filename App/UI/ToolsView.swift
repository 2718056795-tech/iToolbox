import SwiftUI

struct ToolsView: View {
    var body: some View {
        group("文件与媒体") {
            tool("链接下载", "小红书、抖音、X 与 M3U8 点播", "arrow.down.circle", highlighted: true) {
                LinkDownloadView()
            }
            separator
            tool("PDF 工具", "合并、拆分、整理页面与压缩", "doc.on.doc") {
                PDFWorkspace()
            }
            separator
            tool("Markdown 笔记", "文档转换、字幕时间轴与本机转写", "note.text") {
                MarkdownTools()
            }
            separator
            tool("无线 U 盘", "与同一网络的电脑互传文件", "externaldrive.connected.to.line.below") {
                DriveView()
            }
            separator
            tool("按大小压缩", "指定图片或视频的目标大小", "arrow.down.right.and.arrow.up.left") {
                CompressionView()
            }
            separator
            tool("格式转换", "照片、实况、视频与 PDF", "photo.on.rectangle.angled") {
                ConversionView()
            }
        }
        group("附近设备") {
            tool("蓝牙扫描", "查看附近设备的信号强度", "antenna.radiowaves.left.and.right") {
                BluetoothView()
            }
            separator
            tool("NFC 标签", nfcSummary, "wave.3.right.circle") {
                NFCView()
            }
        }
    }

    private var nfcSummary: String {
        #if STANDALONE && canImport(CoreNFC) && !targetEnvironment(simulator)
        "读取标签，写入文本或网址"
        #else
        "读写需要独立签名版和 NFC 权限"
        #endif
    }

    private var separator: some View { Divider().padding(.leading, 42) }

    private func group<Rows: View>(_ name: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(name).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .padding(.leading, 15).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0, content: rows)
                .padding(.horizontal, 17).padding(.vertical, 4)
                .panelSurface()
        }
    }

    private func tool<Destination: View>(_ name: String, _ subtitle: String, _ icon: String,
                                         highlighted: Bool = false, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title3.weight(.medium))
                    .foregroundStyle(highlighted ? Color.toolboxTint : .secondary)
                    .frame(width: 30).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.body.weight(highlighted ? .semibold : .regular))
                    Text(subtitle).font(.footnote)
                        .foregroundStyle(highlighted ? Color.toolboxTint : .secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PanelButtonStyle())
        .accessibilityIdentifier("tool-" + name)
    }
}
