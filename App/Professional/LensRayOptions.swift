import SwiftUI

enum LensRayMode: Equatable {
    case all, single(Int), hidden

    func description(for trace: LensTrace) -> String {
        switch self {
        case .all: return "\(trace.fans.count) 个视场，\(trace.rayCount) 条光线"
        case .single(let i): return trace.fans.indices.contains(i) ? trace.fans[i].name : ""
        case .hidden: return "已隐藏"
        }
    }

    private static let colors: [Color] = [
        .adaptive(0xA94903, 0xFFAE55), .adaptive(0x145BCE, 0x71A8FF),
        .adaptive(0xB41E56, 0xFF719D), .adaptive(0x006D81, 0x68D9F0),
        .adaptive(0x7638AC, 0xCE9CFF), .adaptive(0x4843B9, 0x9F9FFF)
    ]

    static func color(_ index: Int) -> Color { colors[index % colors.count] }
}

struct LensRayOptions: View {
    let trace: LensTrace
    @Binding var mode: LensRayMode
    let notices: [String]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            List {
                if !trace.fans.isEmpty {
                    Section {
                        if trace.fans.count > 1 {
                            option(.all, "全部视场", id: "all", icon: "square.stack.3d.up")
                        }
                        ForEach(trace.fans.indices, id: \.self) { index in
                            let fan = trace.fans[index]
                            option(trace.fans.count == 1 ? .all : .single(index), fan.name, id: "field-\(index)",
                                   icon: "line.diagonal", color: LensRayMode.color(index))
                        }
                        option(.hidden, "隐藏光线", id: "off", icon: "eye.slash")
                    } header: {
                        Text("显示范围")
                    } footer: {
                        Text("颜色区分视场。沿子午面追迹，显示能通过各面的主光线和边缘光线。")
                    }
                    Section("追迹条件") {
                        LabeledContent("参考波长", value: OpticsDocument.number(trace.wavelength * 1000) + " nm")
                        if let stop = trace.stopNumber {
                            LabeledContent("光阑参考面", value: "S\(stop)")
                        }
                        LabeledContent("合计", value: LensRayMode.all.description(for: trace))
                    }
                }
                let details = trace.notes + notices
                if !details.isEmpty {
                    Section("读取说明") {
                        ForEach(details.indices, id: \.self) { index in
                            Text(details[index]).font(.subheadline)
                        }
                    }
                }
            }
            .navigationTitle(trace.fans.isEmpty ? "读取说明" : "光线")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .tint(Color.toolboxTint)
        }
        .presentationDetents(typeSize.isAccessibilitySize || trace.fans.count > 3 ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func option(_ value: LensRayMode, _ title: String, id: String, icon: String,
                        color: Color = .secondary) -> some View {
        Button {
            mode = value
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.body.weight(.bold)).foregroundStyle(color)
                    .frame(width: 24).accessibilityHidden(true)
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 0)
                if mode == value {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.toolboxTint)
                }
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(mode == value ? .isSelected : [])
        .accessibilityIdentifier("optics-rays-\(id)")
    }
}
