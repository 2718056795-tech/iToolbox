import SwiftUI

struct ToolsView: View {
    var body: some View {
        tool("链接下载", "从小红书、抖音、X 等保存视频和图片", "arrow.down.circle.fill", .indigo) {
            LinkDownloadView()
        }
        tool("无线 U 盘", "在同一局域网用浏览器传文件", "externaldrive.connected.to.line.below.fill", .blue) {
            DriveView()
        }
        tool("按大小压缩", "将照片或视频压缩到指定大小", "arrow.down.right.and.arrow.up.left", .green) {
            CompressionView()
        }
        tool("格式转换", "图片、实况照片、视频与 PDF", "photo.on.rectangle.angled", .purple) {
            ConversionView()
        }
        tool("蓝牙扫描", "查看附近 BLE 设备的信号变化", "antenna.radiowaves.left.and.right", .teal) {
            BluetoothView()
        }
        tool("NFC 标签", "读取标签，写入文本或网址", "wave.3.right.circle.fill", .orange) {
            NFCView()
        }
    }

    private func tool<Destination: View>(_ name: String, _ subtitle: String, _ icon: String,
                                         _ color: Color, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            Panel {
                HStack(spacing: 13) {
                    Image(systemName: icon).font(.title2.weight(.semibold))
                        .foregroundStyle(color).frame(width: 46, height: 46)
                        .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(name).font(.headline)
                        Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(.secondary).font(.footnote.bold())
                }
            }
        }.buttonStyle(PanelButtonStyle())
        .accessibilityIdentifier("tool-" + name)
    }
}
